import Foundation
import SwiftUI
import AppKit
import CoreGraphics
import PDFKit
import AexusCore

// MARK: - Pure Outline Tree, Spatial Card Board & Multi-Format Export Engines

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

        // Resolve valid parent pointers (guard against self-loops, missing parents, and multi-node cycles)
        var validParentById: [UUID: UUID?] = [:]
        for node in nodes {
            guard let pid = node.parentId, pid != node.id, byId[pid] != nil else {
                validParentById[node.id] = nil
                continue
            }
            if createsCycle(startId: node.id, candidateParentId: pid, byId: byId) {
                validParentById[node.id] = nil
            } else {
                validParentById[node.id] = pid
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
        let normalizedColor = colorHexFilter.map { StudyDesignTokens.normalizedHighlightHex($0) }
        let cleanTag = tagFilter?.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines)).lowercased()
        let isFiltering = !cleanQuery.isEmpty || normalizedColor != nil || (cleanTag != nil && !cleanTag!.isEmpty)

        var visibleSubtreeIds = Set<UUID>()
        if isFiltering {
            var matchMemo: [UUID: Bool] = [:]
            var matchVisiting = Set<UUID>()

            func matchesSelf(_ node: StudyTreeNodeInput) -> Bool {
                if let normalizedColor {
                    let nodeHex = StudyDesignTokens.normalizedHighlightHex(node.colorHex)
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
                    let haystack = [
                        node.title,
                        node.quoteText,
                        node.commentText,
                        node.tags.joined(separator: " ")
                    ].joined(separator: "\n").lowercased()
                    if !haystack.contains(cleanQuery) {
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

    private static func createsCycle(
        startId: UUID,
        candidateParentId: UUID,
        byId: [UUID: StudyTreeNodeInput]
    ) -> Bool {
        var cur: UUID? = candidateParentId
        var guardSet: Set<UUID> = [startId]
        while let id = cur {
            if !guardSet.insert(id).inserted {
                return true
            }
            cur = byId[id]?.parentId
        }
        return false
    }
}

// MARK: - Markdown / Indented Text Outline Importer (Ported from StudyOutlineView.tsx)

public struct ParsedMarkdownOutlineEntry: Equatable, Sendable {
    public let tempIndex: Int
    public let parentTempIndex: Int?
    public let title: String
    public let quoteText: String
    public let commentText: String
    public let tags: [String]
}

public enum StudyMarkdownOutlineImporter {
    /// Parses Markdown headings (`#` ~ `######`), indented bullets (`-`, `*`, `1.`), and `>` blockquotes
    /// into a clean parent-indexed hierarchy ready for batch card creation.
    public static func parse(_ rawText: String) -> [ParsedMarkdownOutlineEntry] {
        let lines = rawText.components(separatedBy: .newlines)
        struct WorkingEntry {
            var level: Int
            var isHeading: Bool
            var title: String
            var quoteLines: [String] = []
            var commentLines: [String] = []
            var tags: [String] = []
            var parentIndex: Int?
        }

        var items: [WorkingEntry] = []
        // Stack of (effectiveDepth, entryIndex)
        var headingStack: [(level: Int, index: Int)] = []
        var bulletStack: [(indent: Int, index: Int)] = []

        for rawLine in lines {
            let trimmedRight = rawLine.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            let trimmed = trimmedRight.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Quote attached to most recent item
            if trimmed.hasPrefix(">") && !items.isEmpty {
                let q = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !q.isEmpty {
                    items[items.count - 1].quoteLines.append(q)
                }
                continue
            }

            // Markdown Heading `# ...`
            if let headingMatch = parseHeading(trimmed) {
                while let last = headingStack.last, last.level >= headingMatch.level {
                    headingStack.removeLast()
                }
                let parentIdx = headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: headingMatch.title)
                let newIdx = items.count
                items.append(
                    WorkingEntry(
                        level: headingMatch.level,
                        isHeading: true,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
                headingStack.append((headingMatch.level, newIdx))
                bulletStack.removeAll()
                continue
            }

            // Indented bullet or numbered item
            if let bulletMatch = parseBullet(rawLine) {
                while let last = bulletStack.last, last.indent >= bulletMatch.indent {
                    bulletStack.removeLast()
                }
                let parentIdx = bulletStack.last?.index ?? headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: bulletMatch.title)
                let newIdx = items.count
                items.append(
                    WorkingEntry(
                        level: bulletMatch.indent,
                        isHeading: false,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
                bulletStack.append((bulletMatch.indent, newIdx))
                continue
            }

            // Plain line: attach as comment if preceded by heading/bullet and indented, else top-level topic
            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if leadingSpaces >= 2, !items.isEmpty {
                items[items.count - 1].commentLines.append(trimmed)
            } else {
                let parentIdx = headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: trimmed)
                items.append(
                    WorkingEntry(
                        level: 1,
                        isHeading: false,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
            }
        }

        return items.enumerated().map { idx, item in
            ParsedMarkdownOutlineEntry(
                tempIndex: idx,
                parentTempIndex: item.parentIndex,
                title: item.title.isEmpty ? "Untitled Topic" : item.title,
                quoteText: item.quoteLines.joined(separator: "\n"),
                commentText: item.commentLines.joined(separator: "\n"),
                tags: item.tags
            )
        }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, title: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (hashes, title)
    }

    private static func parseBullet(_ rawLine: String) -> (indent: Int, title: String)? {
        var spaceEquivalent = 0
        var consumed = 0
        for ch in rawLine {
            if ch == " " {
                spaceEquivalent += 1
                consumed += 1
            } else if ch == "\t" {
                spaceEquivalent += 2
                consumed += 1
            } else {
                break
            }
        }
        let remainder = String(rawLine.dropFirst(consumed))
        if remainder.hasPrefix("- ") || remainder.hasPrefix("* ") || remainder.hasPrefix("+ ") {
            var body = String(remainder.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("[ ] ") || body.lowercased().hasPrefix("[x] ") {
                body = String(body.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            return body.isEmpty ? nil : (spaceEquivalent / 2, body)
        }
        if let dotRange = remainder.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
            let body = String(remainder[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : (spaceEquivalent / 2, body)
        }
        return nil
    }

    private static func extractInlineTags(from raw: String) -> (cleanTitle: String, tags: [String]) {
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s)#([A-Za-z0-9_\-\u4E00-\u9FA5/]+)"#) else {
            return (raw, [])
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (raw, []) }

        var tags: [String] = []
        for match in matches {
            let tag = ns.substring(with: match.range(at: 1))
            if !tags.contains(tag) {
                tags.append(tag)
            }
        }
        let stripped = regex.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespaces)
        return (stripped.isEmpty ? raw : stripped, tags)
    }
}

// MARK: - Spatial MindMap Card Board Layout Engine

public struct StudyBoardCardPlacement: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let node: StudyTreeNodeInput
    public let frame: CGRect
    public let depth: Int
    public let childCount: Int
    public let hiddenCount: Int
}

public struct StudyBoardConnectorEdge: Identifiable, Equatable, Sendable {
    public var id: String { "\(fromId.uuidString)->\(toId.uuidString)" }
    public let fromId: UUID
    public let toId: UUID
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint
    public let colorHex: String
}

public struct StudyBoardLayoutResult: Equatable, Sendable {
    public let placements: [StudyBoardCardPlacement]
    public let edges: [StudyBoardConnectorEdge]
    public let canvasSize: CGSize
}

public enum StudyBoardLayoutEngine {
    public static let cardWidth: CGFloat = 264
    public static let baseCardHeight: CGFloat = 114
    public static let snapshotCardHeight: CGFloat = 178
    public static let horizontalGap: CGFloat = 76
    public static let verticalGap: CGFloat = 22
    public static let canvasPadding: CGFloat = 72

    /// Deterministic left-to-right MarginNote MindMap tree card layout with zero node overlap.
    public static func computeLayout(nodes: [StudyTreeNodeInput]) -> StudyBoardLayoutResult {
        guard !nodes.isEmpty else {
            return StudyBoardLayoutResult(placements: [], edges: [], canvasSize: CGSize(width: 720, height: 480))
        }

        var byId: [UUID: StudyTreeNodeInput] = [:]
        for n in nodes { byId[n.id] = n }

        var childrenByParent: [UUID?: [StudyTreeNodeInput]] = [:]
        for n in nodes {
            let pid: UUID? = {
                guard let raw = n.parentId, raw != n.id, byId[raw] != nil else { return nil }
                return raw
            }()
            childrenByParent[pid, default: []].append(n)
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        func cardHeight(for node: StudyTreeNodeInput) -> CGFloat {
            if node.hasSnapshot { return snapshotCardHeight }
            if !node.commentText.isEmpty && !node.quoteText.isEmpty { return 134 }
            return baseCardHeight
        }

        var subtreeHeightById: [UUID: CGFloat] = [:]
        var visiting = Set<UUID>()
        func measureSubtree(_ node: StudyTreeNodeInput) -> CGFloat {
            if let cached = subtreeHeightById[node.id] { return cached }
            guard visiting.insert(node.id).inserted else { return cardHeight(for: node) }
            let ownH = cardHeight(for: node)
            let kids = node.isCollapsed ? [] : (childrenByParent[node.id] ?? [])
            if kids.isEmpty {
                visiting.remove(node.id)
                subtreeHeightById[node.id] = ownH
                return ownH
            }
            var kidsTotal: CGFloat = 0
            for (i, kid) in kids.enumerated() {
                if i > 0 { kidsTotal += verticalGap }
                kidsTotal += measureSubtree(kid)
            }
            let resolved = max(ownH, kidsTotal)
            visiting.remove(node.id)
            subtreeHeightById[node.id] = resolved
            return resolved
        }

        let roots = childrenByParent[nil] ?? nodes
        for root in roots {
            _ = measureSubtree(root)
        }

        var placements: [StudyBoardCardPlacement] = []
        var placementById: [UUID: StudyBoardCardPlacement] = [:]
        var edges: [StudyBoardConnectorEdge] = []
        var placedSet = Set<UUID>()

        func placeSubtree(_ node: StudyTreeNodeInput, depth: Int, topY: CGFloat) {
            guard placedSet.insert(node.id).inserted else { return }
            let subH = subtreeHeightById[node.id] ?? cardHeight(for: node)
            let ownH = cardHeight(for: node)
            let x = canvasPadding + CGFloat(depth) * (cardWidth + horizontalGap)
            let y = topY + (subH - ownH) * 0.5
            let allKids = childrenByParent[node.id] ?? []
            let visibleKids = node.isCollapsed ? [] : allKids
            let hidden = node.isCollapsed ? allKids.count : 0

            let placement = StudyBoardCardPlacement(
                id: node.id,
                node: node,
                frame: CGRect(x: x, y: y, width: cardWidth, height: ownH),
                depth: depth,
                childCount: allKids.count,
                hiddenCount: hidden
            )
            placements.append(placement)
            placementById[node.id] = placement

            guard !visibleKids.isEmpty else { return }
            var kidsStackH: CGFloat = 0
            for (i, kid) in visibleKids.enumerated() {
                if i > 0 { kidsStackH += verticalGap }
                kidsStackH += subtreeHeightById[kid.id] ?? cardHeight(for: kid)
            }
            var cursorY = topY + max(0, (subH - kidsStackH) * 0.5)
            for kid in visibleKids {
                let kidSubH = subtreeHeightById[kid.id] ?? cardHeight(for: kid)
                placeSubtree(kid, depth: depth + 1, topY: cursorY)
                if let childPlacement = placementById[kid.id] {
                    let start = CGPoint(x: placement.frame.maxX, y: placement.frame.midY)
                    let end = CGPoint(x: childPlacement.frame.minX, y: childPlacement.frame.midY)
                    let dx = max(28, (end.x - start.x) * 0.52)
                    edges.append(
                        StudyBoardConnectorEdge(
                            fromId: node.id,
                            toId: kid.id,
                            start: start,
                            control1: CGPoint(x: start.x + dx, y: start.y),
                            control2: CGPoint(x: end.x - dx, y: end.y),
                            end: end,
                            colorHex: StudyDesignTokens.normalizedHighlightHex(kid.colorHex)
                        )
                    )
                }
                cursorY += kidSubH + verticalGap
            }
        }

        var rootCursorY = canvasPadding
        for root in roots {
            let h = subtreeHeightById[root.id] ?? cardHeight(for: root)
            placeSubtree(root, depth: 0, topY: rootCursorY)
            rootCursorY += h + verticalGap * 1.6
        }

        // Catch any orphaned cycle nodes safely
        for node in nodes where !placedSet.contains(node.id) {
            let ownH = cardHeight(for: node)
            let frame = CGRect(x: canvasPadding, y: rootCursorY, width: cardWidth, height: ownH)
            placements.append(
                StudyBoardCardPlacement(
                    id: node.id,
                    node: node,
                    frame: frame,
                    depth: 0,
                    childCount: 0,
                    hiddenCount: 0
                )
            )
            rootCursorY += ownH + verticalGap
        }

        let maxX = placements.map(\.frame.maxX).max() ?? 640
        let maxY = placements.map(\.frame.maxY).max() ?? 420
        return StudyBoardLayoutResult(
            placements: placements,
            edges: edges,
            canvasSize: CGSize(width: max(760, maxX + canvasPadding), height: max(500, maxY + canvasPadding))
        )
    }
}

// MARK: - Multi-Format Study Export Engine (Markdown / Anki TSV / CSV / HTML / Vector PDF)

public enum StudyExportFormatKind: String, CaseIterable, Identifiable, Sendable {
    case markdown
    case ankiTSV
    case ankiCSV
    case htmlReport
    case pdfReport
    case annotatedSourcePDF

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: return "Markdown 精读笔记 (.md)"
        case .ankiTSV: return "Anki 制卡包 (.tsv)"
        case .ankiCSV: return "通用表格闪卡 (.csv)"
        case .htmlReport: return "可打印 HTML 讲义 (.html)"
        case .pdfReport: return "排版 PDF 精读报告 (.pdf)"
        case .annotatedSourcePDF: return "带批注高亮原书 PDF (.pdf)"
        }
    }

    public var subtitle: String {
        switch self {
        case .markdown: return "保留大纲树层级、原文引用、页码锚点 (P.X)、批注与标签"
        case .ankiTSV: return "原生兼容 Anki 导入头 (#separator:tab)、Cloze 挖空与页码出处"
        case .ankiCSV: return "UTF-8 标准 CSV，兼容 Excel / Notion / Quizlet 闪卡导入"
        case .htmlReport: return "Apple Light Paper 杂志级排版讲义，内嵌框选截图 Base64"
        case .pdfReport: return "多页高分辨率矢量排版 PDF 读书报告，适合归档与打印"
        case .annotatedSourcePDF: return "将多色荧光高亮、框选矩形与批注气泡直接烘焙写入原 PDF 页面"
        }
    }

    public var systemImage: String {
        switch self {
        case .markdown: return "doc.plaintext"
        case .ankiTSV: return "rectangle.stack.badge.play"
        case .ankiCSV: return "tablecells"
        case .htmlReport: return "safari"
        case .pdfReport: return "doc.richtext"
        case .annotatedSourcePDF: return "highlighter"
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .ankiTSV: return "tsv"
        case .ankiCSV: return "csv"
        case .htmlReport: return "html"
        case .pdfReport, .annotatedSourcePDF: return "pdf"
        }
    }
}

public struct StudyFlashcardExportItem: Sendable {
    public let front: String
    public let back: String
    public let clozeSource: String?
    public let pageIndex: Int?
    public let tags: [String]

    public init(front: String, back: String, clozeSource: String?, pageIndex: Int?, tags: [String]) {
        self.front = front
        self.back = back
        self.clozeSource = clozeSource
        self.pageIndex = pageIndex
        self.tags = tags
    }
}

public enum StudyExportFormatter {
    public static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let parts = raw.components(separatedBy: invalid).joined(separator: "-")
        let collapsed = parts.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? "Study-Notes" : String(collapsed.prefix(80))
    }

    /// Builds hierarchical Markdown outline with `(P.X)` citations, blockquotes, comments, and `#tags`.
    public static func buildMarkdown(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> String {
        let flat = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        var lines: [String] = ["# \(documentTitle.isEmpty ? "Study Notes" : documentTitle)", ""]

        for row in flat {
            let item = row.node
            let headingTitle = item.title.isEmpty
                ? String(item.quoteText.prefix(48)).replacingOccurrences(of: "\n", with: " ")
                : item.title
            let resolvedHeading = headingTitle.isEmpty ? "摘录卡片" : headingTitle
            let pageBadge = " *(P.\(item.pageIndex + 1))*"
            let tagBadges = item.tags.isEmpty
                ? ""
                : " " + item.tags.map { "`#\($0)`" }.joined(separator: " ")

            if row.depth == 0 {
                lines.append("## \(resolvedHeading)\(pageBadge)\(tagBadges)")
            } else {
                let indent = String(repeating: "  ", count: max(0, row.depth - 1))
                lines.append("\(indent)- **\(resolvedHeading)**\(pageBadge)\(tagBadges)")
            }

            let bodyIndent = row.depth == 0 ? "" : String(repeating: "  ", count: row.depth)
            let cleanQuote = item.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanQuote.isEmpty && cleanQuote != resolvedHeading {
                let quoted = cleanQuote
                    .components(separatedBy: .newlines)
                    .map { "\(bodyIndent)> \($0)" }
                    .joined(separator: "\n")
                lines.append(quoted)
            }

            if includeComments {
                let cleanComment = item.commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanComment.isEmpty {
                    let commented = cleanComment
                        .components(separatedBy: .newlines)
                        .map { "\(bodyIndent)\($0)" }
                        .joined(separator: "\n")
                    lines.append(commented)
                }
            }
            lines.append("")
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Builds Anki-ready `.tsv` with `#separator:tab`, `#html:true`, `#tags column:3`.
    public static func buildAnkiTSV(cards: [StudyFlashcardExportItem]) -> String {
        var lines: [String] = [
            "#separator:tab",
            "#html:true",
            "#tags column:3"
        ]
        for card in cards {
            let frontRaw = resolvedFrontText(for: card)
            guard !frontRaw.isEmpty else { continue }
            let front = sanitizeTSVField(escapeHTML(frontRaw))
            var backParts: [String] = [escapeHTML(card.back.isEmpty ? frontRaw : card.back)]
            if let page = card.pageIndex {
                backParts.append("<small>(P.\(page + 1))</small>")
            }
            let back = sanitizeTSVField(backParts.joined(separator: "<br>"))
            let tags = card.tags
                .map { $0.replacingOccurrences(of: #"\s+"#, with: "_", options: .regularExpression) }
                .joined(separator: " ")
            lines.append("\(front)\t\(back)\t\(tags)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Builds standard RFC-4180 CSV flashcard table (`Front,Back,Cloze,Page,Tags`).
    public static func buildAnkiCSV(cards: [StudyFlashcardExportItem]) -> String {
        var rows: [String] = ["Front,Back,ClozeSource,Page,Tags"]
        for card in cards {
            let front = csvCell(resolvedFrontText(for: card))
            let back = csvCell(card.back)
            let cloze = csvCell(card.clozeSource ?? "")
            let page = card.pageIndex.map { "P.\($0 + 1)" } ?? ""
            let tags = csvCell(card.tags.joined(separator: " "))
            rows.append("\(front),\(back),\(cloze),\(page),\(tags)")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// Builds a standalone editorial Apple Light Paper HTML study report with embedded snapshot images.
    public static func buildHTMLReport(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> String {
        let flat = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        let safeTitle = escapeHTML(documentTitle.isEmpty ? "Study Notes" : documentTitle)

        var cardsHTML: [String] = []
        for row in flat {
            let item = row.node
            let hex = StudyDesignTokens.normalizedHighlightHex(item.colorHex)
            let indentPx = min(row.depth * 24, 144)
            let heading = escapeHTML(item.title.isEmpty ? "摘录卡片" : item.title)
            let quote = escapeHTML(item.quoteText).replacingOccurrences(of: "\n", with: "<br>")
            let comment = escapeHTML(item.commentText).replacingOccurrences(of: "\n", with: "<br>")
            let tagsHTML = item.tags.map { "<span class=\"tag\">#\(escapeHTML($0))</span>" }.joined(separator: " ")

            var imgTag = ""
            if let snapPath = item.snapshotImagePath,
               !snapPath.isEmpty,
               let data = try? Data(contentsOf: URL(fileURLWithPath: snapPath)),
               !data.isEmpty {
                let b64 = data.base64EncodedString()
                imgTag = "<div class=\"snapshot\"><img src=\"data:image/png;base64,\(b64)\" alt=\"Excerpt Snapshot\" /></div>"
            }

            let quoteBlock = quote.isEmpty ? "" : "<blockquote>\(quote)</blockquote>"
            let commentBlock = (includeComments && !comment.isEmpty) ? "<div class=\"comment\">\(comment)</div>" : ""

            cardsHTML.append("""
            <article class="card" style="margin-left:\(indentPx)px; border-left-color:\(hex);">
              <header>
                <h3>\(heading)</h3>
                <span class="page">P.\(item.pageIndex + 1)</span>
              </header>
              \(quoteBlock)
              \(imgTag)
              \(commentBlock)
              \(tagsHTML.isEmpty ? "" : "<footer class=\"tags\">\(tagsHTML)</footer>")
            </article>
            """)
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="UTF-8" />
          <title>\(safeTitle) — 精读报告</title>
          <style>
            :root { color-scheme: light dark; }
            body {
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
              max-width: 840px; margin: 40px auto; padding: 0 28px;
              background: #F9F8F5; color: #1D1D1F; line-height: 1.62;
            }
            h1 { font-size: 28px; letter-spacing: -0.02em; margin-bottom: 6px; }
            .meta { color: #6E6E73; font-size: 13px; margin-bottom: 28px; padding-bottom: 14px; border-bottom: 1px solid rgba(0,0,0,0.09); }
            .card {
              background: #FFFFFF; border-radius: 10px; padding: 14px 18px; margin-bottom: 14px;
              border: 1px solid rgba(0,0,0,0.07); border-left-width: 4px;
              box-shadow: 0 1px 3px rgba(0,0,0,0.03);
            }
            .card header { display: flex; justify-content: space-between; align-items: baseline; gap: 12px; }
            .card h3 { margin: 0; font-size: 15.5px; font-weight: 600; }
            .page { font-size: 12px; font-weight: 600; color: #8F6000; background: rgba(229,169,0,0.14); padding: 2px 8px; border-radius: 999px; }
            blockquote { margin: 10px 0 0; padding: 8px 12px; background: #F5F4F0; border-radius: 6px; font-size: 13.5px; color: #3A3A3C; }
            .comment { margin-top: 10px; font-size: 13.5px; color: #1D1D1F; }
            .snapshot img { max-width: 100%; border-radius: 6px; margin-top: 10px; border: 1px solid rgba(0,0,0,0.08); }
            .tags { margin-top: 8px; display: flex; flex-wrap: wrap; gap: 6px; }
            .tag { font-size: 11.5px; color: #515154; background: #EFEFF4; padding: 1px 7px; border-radius: 5px; }
            @media print { body { background: #FFFFFF; margin: 0; } .card { break-inside: avoid; } }
          </style>
        </head>
        <body>
          <h1>\(safeTitle)</h1>
          <div class="meta">共 \(flat.count) 张精读摘录卡片 · 由 Aexus Notes Study Studio 导出</div>
          \(cardsHTML.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    /// Renders a paginated multi-page vector PDF study report to `Data` using CoreText framesetting.
    public static func renderPDFReportData(
        documentTitle: String,
        nodes: [StudyTreeNodeInput],
        includeComments: Bool = true
    ) -> Data {
        let flat = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        let attr = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 12
        attr.append(
            NSAttributedString(
                string: (documentTitle.isEmpty ? "Study Notes" : documentTitle) + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 20, weight: .bold),
                    .foregroundColor: NSColor.black,
                    .paragraphStyle: titleStyle
                ]
            )
        )

        let subtitleStyle = NSMutableParagraphStyle()
        subtitleStyle.paragraphSpacing = 18
        attr.append(
            NSAttributedString(
                string: "Aexus Notes Study Studio · 共 \(flat.count) 张精读摘录卡片\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: NSColor.darkGray,
                    .paragraphStyle: subtitleStyle
                ]
            )
        )

        for row in flat {
            let item = row.node
            let indentPt = CGFloat(min(row.depth, 5)) * 18.0

            let headingPara = NSMutableParagraphStyle()
            headingPara.firstLineHeadIndent = indentPt
            headingPara.headIndent = indentPt
            headingPara.paragraphSpacingBefore = 8
            headingPara.paragraphSpacing = 4

            let headingTitle = item.title.isEmpty ? "摘录卡片" : item.title
            let tagSuffix = item.tags.isEmpty ? "" : "  " + item.tags.map { "#\($0)" }.joined(separator: " ")
            attr.append(
                NSAttributedString(
                    string: "[\(row.depth == 0 ? "■" : "•")] \(headingTitle)  (P.\(item.pageIndex + 1))\(tagSuffix)\n",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: row.depth == 0 ? 13 : 11.5, weight: .semibold),
                        .foregroundColor: NSColor.black,
                        .paragraphStyle: headingPara
                    ]
                )
            )

            let cleanQuote = item.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanQuote.isEmpty && cleanQuote != headingTitle {
                let quotePara = NSMutableParagraphStyle()
                quotePara.firstLineHeadIndent = indentPt + 10
                quotePara.headIndent = indentPt + 10
                quotePara.lineSpacing = 3
                quotePara.paragraphSpacing = 4
                attr.append(
                    NSAttributedString(
                        string: "“\(cleanQuote)”\n",
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                            .foregroundColor: NSColor(calibratedWhite: 0.25, alpha: 1.0),
                            .paragraphStyle: quotePara
                        ]
                    )
                )
            }

            if includeComments {
                let cleanComment = item.commentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanComment.isEmpty {
                    let commentPara = NSMutableParagraphStyle()
                    commentPara.firstLineHeadIndent = indentPt + 10
                    commentPara.headIndent = indentPt + 10
                    commentPara.lineSpacing = 3
                    commentPara.paragraphSpacing = 6
                    attr.append(
                        NSAttributedString(
                            string: "\(cleanComment)\n",
                            attributes: [
                                .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
                                .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1.0),
                                .paragraphStyle: commentPara
                            ]
                        )
                    )
                }
            }
        }

        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let textRect = mediaBox.insetBy(dx: 52, dy: 54)
        var currentRange = CFRange(location: 0, length: 0)
        let totalLength = attr.length

        while currentRange.location < totalLength {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)

            let path = CGPath(rect: textRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
            CTFrameDraw(frame, ctx)

            let visibleRange = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()

            if visibleRange.length <= 0 {
                break
            }
            currentRange.location += visibleRange.length
        }
        ctx.closePDF()
        return pdfData as Data
    }

    /// Bakes `StudyExcerpt` highlights, snapshot boxes, and comment notes directly into a copy of `sourcePDFURL` via `PDFKit`.
    public static func renderAnnotatedSourcePDFData(
        sourcePDFURL: URL,
        excerpts: [StudyExcerpt]
    ) -> Data? {
        guard let pdfDoc = PDFDocument(url: sourcePDFURL) else { return nil }
        for excerpt in excerpts {
            guard excerpt.pageIndex >= 0,
                  excerpt.pageIndex < pdfDoc.pageCount,
                  let page = pdfDoc.page(at: excerpt.pageIndex) else {
                continue
            }
            let pageBounds = page.bounds(for: .cropBox)
            let targetRect: CGRect
            if let norm = excerpt.rect, norm.isValid {
                targetRect = norm.pdfPageRect(in: pageBounds)
            } else if !excerpt.quoteText.isEmpty,
                      let firstSel = pdfDoc.findString(String(excerpt.quoteText.prefix(48)), withOptions: [.caseInsensitive]).first,
                      firstSel.pages.contains(page) {
                targetRect = firstSel.bounds(for: page)
            } else {
                continue
            }
            guard targetRect.width > 1, targetRect.height > 1 else { continue }

            let subtype: PDFAnnotationSubtype = excerpt.kind == .rectSnapshot ? .square : .highlight
            let annotation = PDFAnnotation(bounds: targetRect, forType: subtype, withProperties: nil)
            let rgba = Color.parseStudyHexRGBA(excerpt.colorHex) ?? (1.0, 0.84, 0.04, 1.0)
            annotation.color = NSColor(
                srgbRed: CGFloat(rgba.red),
                green: CGFloat(rgba.green),
                blue: CGFloat(rgba.blue),
                alpha: excerpt.kind == .rectSnapshot ? 0.85 : 0.38
            )
            let noteParts = [excerpt.cardTitle, excerpt.commentText]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !noteParts.isEmpty {
                annotation.contents = noteParts.joined(separator: "\n")
            }
            page.addAnnotation(annotation)
        }
        return pdfDoc.dataRepresentation()
    }

    // MARK: - Internal String Escaping Helpers

    private static func resolvedFrontText(for card: StudyFlashcardExportItem) -> String {
        if let cloze = card.clozeSource, !cloze.isEmpty,
           let regex = try? NSRegularExpression(pattern: #"\{\{(?:c\d+::)?([^{}:]+)(?:::([^{}]+))?\}\}"#) {
            let ns = cloze as NSString
            let matches = regex.matches(in: cloze, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var out = ""
                var cursor = 0
                for match in matches {
                    if match.range.location > cursor {
                        out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    }
                    let hintRange = match.range(at: 2)
                    let hint = hintRange.location != NSNotFound ? ns.substring(with: hintRange) : "…"
                    out += "[\(hint)]"
                    cursor = match.range.location + match.range.length
                }
                if cursor < ns.length {
                    out += ns.substring(from: cursor)
                }
                return out.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return card.front.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func sanitizeTSVField(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: "<br>")
            .replacingOccurrences(of: "\n", with: "<br>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func csvCell(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
