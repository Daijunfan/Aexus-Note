import Foundation
import CoreGraphics

// MARK: - Publication-Grade Draw.io Template Gallery & Bi-Directional Note/Folder Compiler

public enum DrawioFlowDirection: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case leftToRight = "LR"
    case topToBottom = "TB"

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .leftToRight: return "Left → Right (LR)"
        case .topToBottom: return "Top → Bottom (TB)"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw {
        case "LR", "leftToRight", "lr":
            self = .leftToRight
        case "TB", "topToBottom", "tb":
            self = .topToBottom
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid DrawioFlowDirection value: \(raw)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum DrawioBuiltInTemplate: String, CaseIterable, Identifiable, Sendable {
    case blankCanvas
    case scientificPipeline
    case multiAgentDAG
    case layeredSystemArchitecture
    case researchPaperMethodology
    case swimlaneProtocol

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blankCanvas: return "Blank Canvas"
        case .scientificPipeline: return "Scientific Paper Pipeline (MathJax)"
        case .multiAgentDAG: return "Multi-Agent Orchestrator DAG"
        case .layeredSystemArchitecture: return "Layered System Architecture"
        case .researchPaperMethodology: return "Research Methodology & Ablation"
        case .swimlaneProtocol: return "Cross-Module Swimlane Flow"
        }
    }

    public var subtitle: String {
        switch self {
        case .blankCanvas: return "Clean infinite Draw.io canvas with 1:1 Note binding"
        case .scientificPipeline: return "Publication-ready figure with LaTeX equations & stage modules"
        case .multiAgentDAG: return "Planner → Parallel Workers → Verifier closed-loop DAG"
        case .layeredSystemArchitecture: return "Presentation, Core Engine, and Storage layers"
        case .researchPaperMethodology: return "Problem formulation, core inovasi, and evaluation matrix"
        case .swimlaneProtocol: return "Multi-actor swimlanes with orthogonal message routing"
        }
    }

    public var icon: String {
        switch self {
        case .blankCanvas: return "square.dashed"
        case .scientificPipeline: return "function"
        case .multiAgentDAG: return "point.3.connected.trianglepath.dotted"
        case .layeredSystemArchitecture: return "square.3.layers.3d"
        case .researchPaperMethodology: return "sparkles.rectangle.stack"
        case .swimlaneProtocol: return "rectangle.split.3x1"
        }
    }

    public var accentHex: String {
        switch self {
        case .blankCanvas: return "#F08705"
        case .scientificPipeline: return "#2563EB"
        case .multiAgentDAG: return "#7C3AED"
        case .layeredSystemArchitecture: return "#0D9488"
        case .researchPaperMethodology: return "#EA580C"
        case .swimlaneProtocol: return "#0284C7"
        }
    }
}

/// Spec for a generated node before XML serialization (supports optional pre-bound `noteId`).
public struct DrawioGeneratedNodeSpec: Sendable {
    public var cellId: String
    public var label: String
    public var noteId: UUID?
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var style: String

    public init(
        cellId: String,
        label: String,
        noteId: UUID? = nil,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        style: String
    ) {
        self.cellId = cellId
        self.label = label
        self.noteId = noteId
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.style = style
    }
}

public struct DrawioGeneratedEdgeSpec: Sendable {
    public var cellId: String
    public var sourceCellId: String
    public var targetCellId: String
    public var label: String
    public var style: String

    public init(
        cellId: String,
        sourceCellId: String,
        targetCellId: String,
        label: String = "",
        style: String = DrawioCompilerEngine.defaultEdgeStyle
    ) {
        self.cellId = cellId
        self.sourceCellId = sourceCellId
        self.targetCellId = targetCellId
        self.label = label
        self.style = style
    }
}

/// Bi-directional compiler transforming Notes/Folders <-> Draw.io `<mxfile>` diagrams and synthesizing topological specs.
public enum DrawioCompilerEngine {
    public static let defaultEdgeStyle =
        "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;"

    private static let palette: [(fill: String, stroke: String, text: String)] = [
        ("#EFF6FF", "#2563EB", "#1E3A8A"), // Academic Blue
        ("#F5F3FF", "#7C3AED", "#4C1D95"), // Violet
        ("#ECFDF5", "#059669", "#064E3B"), // Emerald
        ("#FFF7ED", "#EA580C", "#7C2D12"), // Warm Amber
        ("#FDF2F8", "#DB2777", "#831843"), // Rose
        ("#F0FDFA", "#0D9488", "#134E4A")  // Teal
    ]

    // MARK: - 1. Folder / Multi-Note Knowledge Subgraph -> Draw.io XML

    /// Compiles a set of `Note`s and their `NoteLink` connections into a clean Sugiyama/layered Draw.io `<mxfile>` diagram
    /// where every vertex carries `<object label="..." aexusNoteId="..."/>` 1:1 binding.
    public static func compileNotesSubgraphToXML(
        notes rawNotes: [Note],
        links: [NoteLink],
        diagramTitle: String,
        direction: DrawioFlowDirection = .leftToRight
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        let notes = rawNotes.filter { !$0.isDeleted }
        guard !notes.isEmpty else {
            return (DrawioDiagram.blankXML(title: diagramTitle), [], 0)
        }

        let noteMap = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let validIds = Set(notes.map(\.id))
        let validLinks = links.filter {
            $0.sourceNoteId != $0.targetNoteId
                && validIds.contains($0.sourceNoteId)
                && validIds.contains($0.targetNoteId)
        }

        // Compute topological layers (Sugiyama rank assignment with cycle-safe Kahn BFS)
        var inDegree: [UUID: Int] = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, 0) })
        var outgoing: [UUID: [UUID]] = [:]
        for link in validLinks {
            outgoing[link.sourceNoteId, default: []].append(link.targetNoteId)
            inDegree[link.targetNoteId, default: 0] += 1
        }

        var rankById: [UUID: Int] = [:]
        var queue: [UUID] = notes
            .filter { (inDegree[$0.id] ?? 0) == 0 }
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.id)
        if queue.isEmpty, let first = notes.first {
            queue.append(first.id)
        }

        var visited = Set<UUID>()
        var queueIndex = 0
        while queueIndex < queue.count {
            let current = queue[queueIndex]
            queueIndex += 1
            guard visited.insert(current).inserted else { continue }
            let r = rankById[current] ?? 0
            rankById[current] = r
            for next in outgoing[current] ?? [] {
                if !visited.contains(next) {
                    rankById[next] = max(rankById[next] ?? 0, r + 1)
                }
                inDegree[next, default: 1] -= 1
                if (inDegree[next] ?? 0) <= 0 && !visited.contains(next) {
                    queue.append(next)
                }
            }
        }
        // Any remaining cycle nodes get assigned clean ranks
        for note in notes where rankById[note.id] == nil {
            rankById[note.id] = 0
        }

        var columns: [Int: [Note]] = [:]
        for note in notes {
            let r = rankById[note.id] ?? 0
            columns[r, default: []].append(note)
        }
        let sortedRanks = columns.keys.sorted()

        let cardW = 220.0
        let cardH = 84.0
        let hGap = 110.0
        let vGap = 42.0
        let startX = 80.0
        let startY = 80.0

        var nodeSpecs: [DrawioGeneratedNodeSpec] = []
        var cellIdByNoteId: [UUID: String] = [:]
        var bindingTuples: [(cellId: String, label: String, noteId: UUID)] = []

        for (colIdx, rank) in sortedRanks.enumerated() {
            let colNotes = (columns[rank] ?? []).sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.updatedAt > rhs.updatedAt
            }
            for (rowIdx, note) in colNotes.enumerated() {
                let cellId = "note_\(note.id.uuidString.prefix(8))_\(colIdx)_\(rowIdx)"
                cellIdByNoteId[note.id] = cellId
                let cleanTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Untitled Note"
                    : note.title.trimmingCharacters(in: .whitespacesAndNewlines)

                let swatch = palette[(colIdx + rowIdx) % palette.count]
                let checklistStats = countChecklist(in: note.document)
                var subtitleParts: [String] = []
                if checklistStats.total > 0 {
                    subtitleParts.append("✓ \(checklistStats.done)/\(checklistStats.total)")
                }
                if !note.tags.isEmpty {
                    subtitleParts.append(note.tags.prefix(2).map { "#\($0)" }.joined(separator: " "))
                }
                if note.hasMath {
                    subtitleParts.append("∑ Math")
                }

                let htmlLabel: String
                if subtitleParts.isEmpty {
                    htmlLabel = "<b>\(DrawioLabelSanitizer.escapeHTMLText(cleanTitle))</b>"
                } else {
                    let metaLine = DrawioLabelSanitizer.escapeHTMLText(subtitleParts.joined(separator: " · "))
                    htmlLabel = "<b>\(DrawioLabelSanitizer.escapeHTMLText(cleanTitle))</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;font-size:11px;color:#64748B;\">\(metaLine)</div>"
                }

                let x: Double
                let y: Double
                if direction == .leftToRight {
                    x = startX + Double(colIdx) * (cardW + hGap)
                    y = startY + Double(rowIdx) * (cardH + vGap)
                } else {
                    x = startX + Double(rowIdx) * (cardW + 64.0)
                    y = startY + Double(colIdx) * (cardH + 88.0)
                }

                let style = "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=\(swatch.fill);strokeColor=\(swatch.stroke);fontColor=\(swatch.text);strokeWidth=2;fontSize=14;fontFamily=PingFang SC;spacing=10;"
                nodeSpecs.append(
                    DrawioGeneratedNodeSpec(
                        cellId: cellId,
                        label: htmlLabel,
                        noteId: note.id,
                        x: x,
                        y: y,
                        width: cardW,
                        height: cardH,
                        style: style
                    )
                )
                bindingTuples.append((cellId: cellId, label: cleanTitle, noteId: note.id))
            }
        }

        var edgeSpecs: [DrawioGeneratedEdgeSpec] = []
        for (idx, link) in validLinks.enumerated() {
            guard let srcCell = cellIdByNoteId[link.sourceNoteId],
                  let dstCell = cellIdByNoteId[link.targetNoteId] else { continue }
            let exitEntry = direction == .leftToRight
                ? "exitX=1;exitY=0.5;exitDx=0;exitDy=0;entryX=0;entryY=0.5;entryDx=0;entryDy=0;"
                : "exitX=0.5;exitY=1;exitDx=0;exitDy=0;entryX=0.5;entryY=0;entryDx=0;entryDy=0;"
            edgeSpecs.append(
                DrawioGeneratedEdgeSpec(
                    cellId: "edge_\(idx)",
                    sourceCellId: srcCell,
                    targetCellId: dstCell,
                    label: "",
                    style: defaultEdgeStyle + exitEntry
                )
            )
            _ = noteMap
        }

        let xml = buildMxFileXML(pageName: diagramTitle, nodes: nodeSpecs, edges: edgeSpecs)
        return (xml, bindingTuples, edgeSpecs.count)
    }

    // MARK: - 2. Single Note Outline / Hierarchy -> Structured Draw.io Diagram

    /// Compiles a single `Note`'s Title, Headings, Subheadings, Checklists, and LaTeX blocks into an architecture tree.
    /// Optionally maps child headings to newly created sub-note UUIDs passed via `childNoteIdsByParagraphId`.
    public static func compileSingleNoteStructureToXML(
        note: Note,
        direction: DrawioFlowDirection = .leftToRight,
        childNoteIdsByParagraphId: [UUID: UUID] = [:]
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        let rootTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Note"
            : note.title.trimmingCharacters(in: .whitespacesAndNewlines)

        struct OutlineNode {
            let id: String
            let paragraphId: UUID?
            let label: String
            let level: Int // 0 = root, 1 = heading, 2 = subheading/item
            let isMath: Bool
            var children: [OutlineNode] = []
        }

        var root = OutlineNode(id: "root_0", paragraphId: nil, label: rootTitle, level: 0, isMath: false)
        var currentH1Index: Int? = nil
        var nodeCounter = 1
        var skippedTitle = false

        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for p in paragraphs {
                    let text = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if !skippedTitle && (p.style == .title || text.caseInsensitiveCompare(rootTitle) == .orderedSame) {
                        skippedTitle = true
                        continue
                    }
                    let cid = "sec_\(nodeCounter)"
                    nodeCounter += 1

                    switch p.style {
                    case .title, .heading:
                        let hNode = OutlineNode(id: cid, paragraphId: p.id, label: text, level: 1, isMath: false)
                        root.children.append(hNode)
                        currentH1Index = root.children.count - 1
                    case .subheading:
                        let subNode = OutlineNode(id: cid, paragraphId: p.id, label: text, level: 2, isMath: false)
                        if let hIdx = currentH1Index {
                            root.children[hIdx].children.append(subNode)
                        } else {
                            root.children.append(subNode)
                        }
                    case .checklist, .bulletList, .numberedList, .dashedList:
                        let prefix = p.style == .checklist ? (p.isChecked ? "☑ " : "☐ ") : "• "
                        let itemNode = OutlineNode(id: cid, paragraphId: p.id, label: prefix + String(text.prefix(48)), level: 2, isMath: false)
                        if let hIdx = currentH1Index {
                            if root.children[hIdx].children.count < 8 {
                                root.children[hIdx].children.append(itemNode)
                            }
                        } else if root.children.count < 12 {
                            root.children.append(itemNode)
                        }
                    default:
                        if root.children.isEmpty && nodeCounter <= 8 {
                            root.children.append(OutlineNode(id: cid, paragraphId: p.id, label: String(text.prefix(52)), level: 1, isMath: false))
                        }
                    }
                }
            case .latex(_, let expr):
                let trimmedExpr = expr.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedExpr.isEmpty else { continue }
                let cid = "math_\(nodeCounter)"
                nodeCounter += 1
                let mathLabel = "$$\(trimmedExpr)$$"
                let mNode = OutlineNode(id: cid, paragraphId: segment.id, label: mathLabel, level: 2, isMath: true)
                if let hIdx = currentH1Index {
                    root.children[hIdx].children.append(mNode)
                } else {
                    root.children.append(mNode)
                }
            default:
                break
            }
        }

        var nodes: [DrawioGeneratedNodeSpec] = []
        var edges: [DrawioGeneratedEdgeSpec] = []
        var bindings: [(cellId: String, label: String, noteId: UUID)] = []

        // Layout tree cleanly without overlaps
        var leafCursor = 0.0
        let levelSpacing = direction == .leftToRight ? 300.0 : 160.0
        let siblingStep = direction == .leftToRight ? 96.0 : 240.0

        @discardableResult
        func place(_ item: OutlineNode, depth: Int) -> Double {
            let centerPos: Double
            if item.children.isEmpty {
                centerPos = 80.0 + leafCursor * siblingStep
                leafCursor += 1.0
            } else {
                var childCenters: [Double] = []
                for child in item.children {
                    let cPos = place(child, depth: depth + 1)
                    childCenters.append(cPos)
                    let exitEntry = direction == .leftToRight
                        ? "exitX=1;exitY=0.5;entryX=0;entryY=0.5;"
                        : "exitX=0.5;exitY=1;entryX=0.5;entryY=0;"
                    edges.append(
                        DrawioGeneratedEdgeSpec(
                            cellId: "e_\(item.id)_\(child.id)",
                            sourceCellId: item.id,
                            targetCellId: child.id,
                            style: defaultEdgeStyle + exitEntry
                        )
                    )
                }
                centerPos = ((childCenters.first ?? 80.0) + (childCenters.last ?? 80.0)) * 0.5
            }

            let w = depth == 0 ? 230.0 : (depth == 1 ? 210.0 : 196.0)
            let h = item.isMath ? 74.0 : (depth == 0 ? 78.0 : 62.0)
            let x = direction == .leftToRight ? (80.0 + Double(depth) * levelSpacing) : (centerPos - w * 0.5)
            let y = direction == .leftToRight ? (centerPos - h * 0.5) : (80.0 + Double(depth) * levelSpacing)

            let swatch = palette[depth % palette.count]
            let style: String
            if depth == 0 {
                style = "rounded=1;arcSize=16;whiteSpace=wrap;html=1;fillColor=#1E293B;strokeColor=#0F172A;fontColor=#FFFFFF;fontStyle=1;fontSize=15;fontFamily=PingFang SC;strokeWidth=2;"
            } else {
                style = "rounded=1;arcSize=12;whiteSpace=wrap;html=1;fillColor=\(swatch.fill);strokeColor=\(swatch.stroke);fontColor=\(swatch.text);fontStyle=\(depth == 1 ? 1 : 0);fontSize=13;fontFamily=PingFang SC;strokeWidth=1.75;"
            }

            let boundId: UUID? = (depth == 0)
                ? note.id
                : item.paragraphId.flatMap { childNoteIdsByParagraphId[$0] }

            let displayLabel = item.isMath ? item.label : DrawioLabelSanitizer.escapeHTMLText(item.label)
            nodes.append(
                DrawioGeneratedNodeSpec(
                    cellId: item.id,
                    label: displayLabel,
                    noteId: boundId,
                    x: x,
                    y: max(40.0, y),
                    width: w,
                    height: h,
                    style: style
                )
            )
            if let boundId {
                bindings.append((cellId: item.id, label: DrawioLabelSanitizer.plainTitle(from: item.label), noteId: boundId))
            }
            return centerPos
        }

        _ = place(root, depth: 0)
        let xml = buildMxFileXML(pageName: rootTitle, nodes: nodes, edges: edges)
        return (xml, bindings, edges.count)
    }

    // MARK: - 3. Reverse Compiler: Draw.io Topological Graph -> Synthesis Specification Note

    /// Compiles a Draw.io diagram and all its bound `Note`s in topological flow order into a rich `NoteDocument`
    /// with clickable `InlineLink.note` references, checklist rollups, and downstream architecture flow.
    public static func compileDiagramToSynthesisDocument(
        diagram: DrawioDiagram,
        bindings: [DrawioNodeBinding],
        directedEdges: [DrawioDirectedNoteEdge],
        notesById: [UUID: Note],
        unlockedNoteIds: Set<UUID>? = nil
    ) -> NoteDocument {
        func isNoteReadable(_ note: Note) -> Bool {
            guard !note.isLocked else {
                return unlockedNoteIds?.contains(note.id) == true
            }
            return true
        }
        let effectiveEdges = directedEdges.isEmpty
            ? extractDirectedEdges(fromXML: diagram.xmlContent)
            : directedEdges
        var paragraphs: [RichParagraph] = []
        let headerTitle = "\(diagram.title) — Architecture Synthesis"
        paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: headerTitle)]))

        // Deduplicate live (non-deleted) bound noteIds while preserving topological flow order
        var uniqueNoteIds: [UUID] = []
        var seen = Set<UUID>()
        for b in bindings {
            guard let note = notesById[b.noteId], !note.isDeleted else { continue }
            if seen.insert(b.noteId).inserted {
                uniqueNoteIds.append(b.noteId)
            }
        }

        let activeEdges = effectiveEdges.filter {
            seen.contains($0.sourceNoteId) && seen.contains($0.targetNoteId) && $0.sourceNoteId != $0.targetNoteId
        }

        var inDegree: [UUID: Int] = Dictionary(uniqueKeysWithValues: uniqueNoteIds.map { ($0, 0) })
        var outgoing: [UUID: [(target: UUID, label: String)]] = [:]
        for edge in activeEdges {
            outgoing[edge.sourceNoteId, default: []].append((edge.targetNoteId, edge.label))
            inDegree[edge.targetNoteId, default: 0] += 1
        }

        var orderedIds: [UUID] = []
        var queue = uniqueNoteIds.filter { (inDegree[$0] ?? 0) == 0 }
        var visited = Set<UUID>()
        var queueIndex = 0
        while queueIndex < queue.count {
            let curr = queue[queueIndex]
            queueIndex += 1
            guard visited.insert(curr).inserted else { continue }
            orderedIds.append(curr)
            for (dst, _) in outgoing[curr] ?? [] {
                inDegree[dst, default: 1] -= 1
                if (inDegree[dst] ?? 0) <= 0 && !visited.contains(dst) {
                    queue.append(dst)
                }
            }
        }
        for id in uniqueNoteIds where !visited.contains(id) {
            orderedIds.append(id)
        }

        var totalChecklist = 0
        var doneChecklist = 0
        for id in orderedIds {
            if let n = notesById[id], !n.isDeleted, isNoteReadable(n) {
                let c = countChecklist(in: n.document)
                totalChecklist += c.total
                doneChecklist += c.done
            }
        }

        let summaryText = "Compiled from Draw.io diagram \"\(diagram.title)\" · \(orderedIds.count) linked module notes · \(activeEdges.count) flow connections"
            + (totalChecklist > 0 ? " · Tasks \(doneChecklist)/\(totalChecklist) completed." : ".")
        paragraphs.append(RichParagraph(style: .blockQuote, runs: [TextRun(text: summaryText, isItalic: true)]))

        var segments: [DocumentSegment] = [.richText(id: UUID(), paragraphs: paragraphs)]

        // Summary Architecture Matrix Table
        if !orderedIds.isEmpty {
            var rows: [[String]] = [["Order", "Module / Node", "Page", "Tasks", "Downstream"]]
            for (idx, nid) in orderedIds.enumerated() {
                guard let note = notesById[nid], !note.isDeleted else { continue }
                let readable = isNoteReadable(note)
                let title = note.title.isEmpty ? "Untitled Note" : note.title
                let pageName = bindings.first(where: { $0.noteId == nid })?.pageName ?? "Page-1"
                let taskStr: String
                if !readable {
                    taskStr = "Locked"
                } else {
                    let c = countChecklist(in: note.document)
                    taskStr = c.total > 0 ? "\(c.done)/\(c.total)" : "—"
                }
                let downTitles = (outgoing[nid] ?? []).compactMap { pair -> String? in
                    guard let dst = notesById[pair.target], !dst.isDeleted else { return nil }
                    return dst.title.isEmpty ? "Untitled" : dst.title
                }
                rows.append(["\(idx + 1)", title, pageName, taskStr, downTitles.isEmpty ? "Terminal" : downTitles.joined(separator: ", ")])
            }
            segments.append(.table(id: UUID(), data: TableData(rows: rows, hasHeaderRow: true)))
        }

        // Per-Module Topological Sections with live clickable Note links
        var bodyParagraphs: [RichParagraph] = []
        for (idx, nid) in orderedIds.enumerated() {
            guard let note = notesById[nid], !note.isDeleted, isNoteReadable(note) else { continue }
            let cleanTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Module"
                : note.title.trimmingCharacters(in: .whitespacesAndNewlines)

            bodyParagraphs.append(
                RichParagraph(
                    style: .heading,
                    runs: [
                        TextRun(text: "\(idx + 1). ", isBold: true),
                        TextRun(
                            text: cleanTitle,
                            isBold: true,
                            link: .note(noteId: note.id, title: cleanTitle)
                        )
                    ]
                )
            )

            if !note.tags.isEmpty {
                let tagRuns = note.tags.map { TextRun(text: "#\($0) ", tagName: $0) }
                bodyParagraphs.append(RichParagraph(style: .body, runs: tagRuns))
            }

            let snippet = note.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if !snippet.isEmpty {
                bodyParagraphs.append(RichParagraph(style: .body, runs: [TextRun(text: snippet)]))
            }

            // Copy checklist items so task state is visible right in the synthesis spec
            for seg in note.document.segments {
                if case .richText(_, let noteParas) = seg {
                    for p in noteParas where p.style == .checklist {
                        let itemText = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !itemText.isEmpty {
                            bodyParagraphs.append(
                                RichParagraph(
                                    style: .checklist,
                                    runs: [TextRun(text: itemText)],
                                    isChecked: p.isChecked
                                )
                            )
                        }
                    }
                }
            }

            let down = outgoing[nid] ?? []
            if !down.isEmpty {
                var runs: [TextRun] = [TextRun(text: "Flows into: ", isBold: true)]
                for (dIdx, edgeItem) in down.enumerated() {
                    guard let dst = notesById[edgeItem.target] else { continue }
                    let dstTitle = dst.title.isEmpty ? "Untitled" : dst.title
                    if dIdx > 0 {
                        runs.append(TextRun(text: "  ·  "))
                    }
                    runs.append(TextRun(text: dstTitle, link: .note(noteId: dst.id, title: dstTitle)))
                }
                bodyParagraphs.append(RichParagraph(style: .body, runs: runs))
            }
        }

        if bodyParagraphs.isEmpty {
            bodyParagraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")]))
        }
        segments.append(.richText(id: UUID(), paragraphs: bodyParagraphs))
        return NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    // MARK: - 4. Publication-Grade Built-In Template Generator

    public static func buildTemplateXML(
        template: DrawioBuiltInTemplate,
        noteIdProvider: (_ moduleTitle: String, _ defaultBody: String) -> UUID?
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        switch template {
        case .blankCanvas:
            return (DrawioDiagram.blankXML(title: "Page-1"), [], 0)

        case .scientificPipeline:
            let modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)] = [
                ("s1", "Data Ingestion & Representation", "<b>Data Ingestion &amp; Representation</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathcal{X} \\in \\mathbb{R}^{B \\times T \\times D}$$</div>", "Raw multimodal corpus preprocessing, tokenization, and tensor normalization.", 70, 170, 220, 96, "#EFF6FF", "#2563EB"),
                ("s2", "Backbone Encoder", "<b>Backbone Encoder</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathbf{Z} = f_{\\theta}(\\mathcal{X})$$</div>", "Hierarchical representation extraction and cross-attention conditioning.", 370, 170, 220, 96, "#F5F3FF", "#7C3AED"),
                ("s3", "Constraint & Policy Head", "<b>Constraint &amp; Policy Head</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathcal{L}_{total} = \\mathcal{L}_{task} + \\lambda \\mathcal{L}_{reg}$$</div>", "Objective optimization, reward shaping, and gradient regularization.", 670, 170, 240, 96, "#ECFDF5", "#059669"),
                ("s4", "Evaluation & Benchmarks", "<b>Evaluation &amp; Benchmarks</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;font-size:11px;color:#64748B;\">SOTA · Ablation · Latency</div>", "Benchmark datasets, ablation matrix, and statistical significance metrics.", 990, 170, 210, 96, "#FFF7ED", "#EA580C")
            ]
            return instantiateModules(pageName: "Scientific Pipeline", modules: modules, edges: [
                ("e1", "s1", "s2", ""),
                ("e2", "s2", "s3", ""),
                ("e3", "s3", "s4", "")
            ], noteIdProvider: noteIdProvider)

        case .multiAgentDAG:
            let modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)] = [
                ("m1", "Orchestrator & Task Planner", "<b>Orchestrator</b><br><font style=\"font-size:11px;\" color=\"#64748B\">Task Decomposition &amp; Specs</font>", "Decomposes high-level user goals into isolated worker contracts and acceptance criteria.", 80, 210, 210, 84, "#1E293B", "#0F172A"),
                ("m2", "Worker Peer A (Core Engine)", "<b>Worker Peer A</b><br><font style=\"font-size:11px;\">Storage &amp; Schema</font>", "Clean-context worker responsible for SQLite WAL schema and repository layer.", 390, 80, 210, 78, "#EFF6FF", "#2563EB"),
                ("m3", "Worker Peer B (UI & Bridge)", "<b>Worker Peer B</b><br><font style=\"font-size:11px;\">120Hz Canvas &amp; Bridge</font>", "Clean-context worker responsible for native macOS UI and WKWebView bridge.", 390, 213, 210, 78, "#F5F3FF", "#7C3AED"),
                ("m4", "Worker Peer C (Test Suite)", "<b>Worker Peer C</b><br><font style=\"font-size:11px;\">Regression &amp; Stress</font>", "Clean-context worker writing deterministic unit and integration tests.", 390, 346, 210, 78, "#F0FDFA", "#0D9488"),
                ("m5", "Strict Multi-Round Auditor", "<b>Verification Gate</b><br><font style=\"font-size:11px;\">3-Round Closed-Loop Audit</font>", "Validates deliverables against every acceptance criterion; rolls back on any defect.", 710, 210, 220, 84, "#FFF7ED", "#EA580C")
            ]
            return instantiateModules(pageName: "Multi-Agent DAG", modules: modules, edges: [
                ("e1", "m1", "m2", "dispatch"),
                ("e2", "m1", "m3", "dispatch"),
                ("e3", "m1", "m4", "dispatch"),
                ("e4", "m2", "m5", "artifact"),
                ("e5", "m3", "m5", "artifact"),
                ("e6", "m4", "m5", "artifact")
            ], noteIdProvider: noteIdProvider)

        case .layeredSystemArchitecture:
            let modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)] = [
                ("l1", "Presentation Shell (SwiftUI + AppKit)", "<b>Presentation Layer</b><br><font style=\"font-size:11px;\">Activity Rail · Split Studio · 120Hz Canvas</font>", "Top-level macOS window ergonomics, keyboard routing, and theme tokens.", 240, 70, 340, 76, "#EFF6FF", "#2563EB"),
                ("l2", "Domain & Fusion Engine", "<b>Domain &amp; Bi-Compiler Engine</b><br><font style=\"font-size:11px;\">1:1 Node-Note Sync · Topological Compiler</font>", "Bidirectional synchronization state machine between Draw.io cells and Aexus Notes.", 240, 200, 340, 76, "#F5F3FF", "#7C3AED"),
                ("l3", "SQLite3 WAL & FTS5 Persistence", "<b>Storage &amp; Index Layer</b><br><font style=\"font-size:11px;\">SQLite3 WAL · FTS5 · .aexusbackup</font>", "ACID persistence, reverse backlink index, and zero-data-loss atomic backups.", 240, 330, 340, 76, "#ECFDF5", "#059669")
            ]
            return instantiateModules(pageName: "System Architecture", modules: modules, edges: [
                ("e1", "l1", "l2", ""),
                ("e2", "l2", "l3", "")
            ], noteIdProvider: noteIdProvider)

        case .researchPaperMethodology:
            let modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)] = [
                ("r1", "Research Bottleneck & Hypothesis", "<b>1. Bottleneck &amp; Hypothesis</b>", "Core failure modes of prior work and our falsifiable core hypothesis.", 80, 180, 220, 78, "#FFF1F2", "#E11D48"),
                ("r2", "Core Mechanism Design", "<b>2. Proposed Mechanism</b>", "Mathematical formulation, architectural novelty, and complexity bounds.", 380, 100, 230, 78, "#EFF6FF", "#2563EB"),
                ("r3", "Theoretical Guarantees", "<b>3. Theoretical Analysis</b>", "Convergence, invariance, or overhead bounds supporting the method.", 380, 260, 230, 78, "#F5F3FF", "#7C3AED"),
                ("r4", "Experiments & Ablation Matrix", "<b>4. Experiments &amp; Ablations</b>", "Main comparison table, component ablations, and visualization case studies.", 700, 180, 230, 78, "#ECFDF5", "#059669")
            ]
            return instantiateModules(pageName: "Paper Methodology", modules: modules, edges: [
                ("e1", "r1", "r2", ""),
                ("e2", "r1", "r3", ""),
                ("e3", "r2", "r4", ""),
                ("e4", "r3", "r4", "")
            ], noteIdProvider: noteIdProvider)

        case .swimlaneProtocol:
            let modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)] = [
                ("p1", "Client Request & Auth", "<b>Client Initiator</b>", "Constructs signed request payload and validates local preconditions.", 90, 140, 200, 76, "#EFF6FF", "#2563EB"),
                ("p2", "Gateway Router & Rate Limiter", "<b>Gateway Router</b>", "Dispatches traffic, enforces quotas, and attaches trace context.", 390, 140, 200, 76, "#F0FDFA", "#0D9488"),
                ("p3", "Execution Worker & Commit", "<b>Execution Worker</b>", "Executes idempotent state mutation and emits completion event.", 690, 140, 200, 76, "#ECFDF5", "#059669")
            ]
            return instantiateModules(pageName: "Protocol Flow", modules: modules, edges: [
                ("e1", "p1", "p2", "RPC"),
                ("e2", "p2", "p3", "Commit")
            ], noteIdProvider: noteIdProvider)
        }
    }

    // MARK: - Helpers

    /// Pure-Swift uncompressed Draw.io `<mxfile>` XML directed edge extractor across all pages.
    /// Ensures `synthesizeActiveDiagramToNote` always resolves topological edges even before a live JS snapshot fires.
    public static func extractDirectedEdges(fromXML xml: String) -> [DrawioDirectedNoteEdge] {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return [] }
        final class MxFileEdgeParser: NSObject, XMLParserDelegate {
            var currentPageNoteByCellId: [String: UUID] = [:]
            var currentPageRawEdges: [(src: String, dst: String, label: String)] = []
            var pendingObjectId: String? = nil
            var pendingObjectNoteId: UUID? = nil
            var pendingObjectLabel: String = ""
            var collected: [DrawioDirectedNoteEdge] = []
            var seenEdges = Set<DrawioDirectedNoteEdge>()

            private func flushPage() {
                for raw in currentPageRawEdges {
                    guard let sNote = currentPageNoteByCellId[raw.src],
                          let tNote = currentPageNoteByCellId[raw.dst],
                          sNote != tNote else { continue }
                    let edge = DrawioDirectedNoteEdge(
                        sourceNoteId: sNote,
                        targetNoteId: tNote,
                        label: DrawioLabelSanitizer.plainTitle(from: raw.label)
                    )
                    if seenEdges.insert(edge).inserted {
                        collected.append(edge)
                    }
                }
                currentPageNoteByCellId.removeAll(keepingCapacity: true)
                currentPageRawEdges.removeAll(keepingCapacity: true)
            }

            func parser(
                _ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]
            ) {
                switch elementName {
                case "diagram":
                    flushPage()
                case "UserObject", "object":
                    pendingObjectId = attributeDict["id"]
                    pendingObjectLabel = attributeDict["label"] ?? ""
                    pendingObjectNoteId = attributeDict["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                case "mxCell":
                    let effectiveCellId = attributeDict["id"] ?? pendingObjectId
                    if attributeDict["vertex"] == "1" {
                        if let cid = effectiveCellId,
                           let nid = pendingObjectNoteId ?? attributeDict["aexusNoteId"].flatMap({ UUID(uuidString: $0) }) {
                            currentPageNoteByCellId[cid] = nid
                        }
                    } else if attributeDict["edge"] == "1" {
                        if let src = attributeDict["source"], let dst = attributeDict["target"], !src.isEmpty, !dst.isEmpty {
                            let lbl = !pendingObjectLabel.isEmpty ? pendingObjectLabel : (attributeDict["value"] ?? "")
                            currentPageRawEdges.append((src: src, dst: dst, label: lbl))
                        }
                    }
                default:
                    break
                }
            }

            func parser(
                _ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?
            ) {
                if elementName == "UserObject" || elementName == "object" {
                    pendingObjectId = nil
                    pendingObjectNoteId = nil
                    pendingObjectLabel = ""
                } else if elementName == "diagram" || elementName == "mxfile" {
                    flushPage()
                }
            }
        }

        let delegate = MxFileEdgeParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.collected
    }

    public static func countChecklist(in document: NoteDocument) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        for seg in document.segments {
            if case .richText(_, let paragraphs) = seg {
                for p in paragraphs where p.style == .checklist {
                    total += 1
                    if p.isChecked { done += 1 }
                }
            }
        }
        return (done, total)
    }

    private static func instantiateModules(
        pageName: String,
        modules: [(id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)],
        edges: [(id: String, src: String, dst: String, label: String)],
        noteIdProvider: (_ moduleTitle: String, _ defaultBody: String) -> UUID?
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        var nodeSpecs: [DrawioGeneratedNodeSpec] = []
        var bindings: [(cellId: String, label: String, noteId: UUID)] = []

        for m in modules {
            let noteId = noteIdProvider(m.title, m.body)
            let fontColor = m.fill == "#1E293B" ? "#FFFFFF" : "#0F172A"
            let style = "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=\(m.fill);strokeColor=\(m.stroke);fontColor=\(fontColor);strokeWidth=2;fontSize=13;fontFamily=PingFang SC;spacing=8;"
            nodeSpecs.append(
                DrawioGeneratedNodeSpec(
                    cellId: m.id,
                    label: m.label,
                    noteId: noteId,
                    x: m.x,
                    y: m.y,
                    width: m.w,
                    height: m.h,
                    style: style
                )
            )
            if let noteId {
                bindings.append((cellId: m.id, label: m.title, noteId: noteId))
            }
        }

        let edgeSpecs = edges.map { e in
            DrawioGeneratedEdgeSpec(
                cellId: e.id,
                sourceCellId: e.src,
                targetCellId: e.dst,
                label: e.label,
                style: defaultEdgeStyle
            )
        }
        let xml = buildMxFileXML(pageName: pageName, nodes: nodeSpecs, edges: edgeSpecs)
        return (xml, bindings, edgeSpecs.count)
    }

    public static func buildMxFileXML(
        pageName: String,
        pageId: String = "page-1",
        nodes: [DrawioGeneratedNodeSpec],
        edges: [DrawioGeneratedEdgeSpec]
    ) -> String {
        var cellLines: [String] = [
            "        <mxCell id=\"0\" />",
            "        <mxCell id=\"1\" parent=\"0\" />"
        ]

        for node in nodes {
            let cid = DrawioLabelSanitizer.escapeXMLAttribute(node.cellId)
            let lbl = DrawioLabelSanitizer.escapeXMLAttribute(node.label)
            let st = DrawioLabelSanitizer.escapeXMLAttribute(node.style)
            if let noteId = node.noteId {
                cellLines.append(
                    """
                            <UserObject label="\(lbl)" aexusNoteId="\(noteId.uuidString)" id="\(cid)">
                              <mxCell style="\(st)" vertex="1" parent="1">
                                <mxGeometry x="\(Int(node.x.rounded()))" y="\(Int(node.y.rounded()))" width="\(Int(node.width.rounded()))" height="\(Int(node.height.rounded()))" as="geometry" />
                              </mxCell>
                            </UserObject>
                    """
                )
            } else {
                cellLines.append(
                    """
                            <mxCell id="\(cid)" value="\(lbl)" style="\(st)" vertex="1" parent="1">
                              <mxGeometry x="\(Int(node.x.rounded()))" y="\(Int(node.y.rounded()))" width="\(Int(node.width.rounded()))" height="\(Int(node.height.rounded()))" as="geometry" />
                            </mxCell>
                    """
                )
            }
        }

        for edge in edges {
            let cid = DrawioLabelSanitizer.escapeXMLAttribute(edge.cellId)
            let src = DrawioLabelSanitizer.escapeXMLAttribute(edge.sourceCellId)
            let dst = DrawioLabelSanitizer.escapeXMLAttribute(edge.targetCellId)
            let lbl = DrawioLabelSanitizer.escapeXMLAttribute(edge.label)
            let st = DrawioLabelSanitizer.escapeXMLAttribute(edge.style)
            cellLines.append(
                """
                        <mxCell id="\(cid)" value="\(lbl)" style="\(st)" edge="1" parent="1" source="\(src)" target="\(dst)">
                          <mxGeometry relative="1" as="geometry" />
                        </mxCell>
                """
            )
        }

        let safePageName = DrawioLabelSanitizer.escapeXMLAttribute(pageName.isEmpty ? "Page-1" : pageName)
        let safePageId = DrawioLabelSanitizer.escapeXMLAttribute(pageId.isEmpty ? "page-1" : pageId)
        return """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="\(safePageId)" name="\(safePageName)">
            <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1800" pageHeight="1100" math="1" shadow="0">
              <root>
        \(cellLines.joined(separator: "\n"))
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
    }

    /// Generates an immediate crisp vector `<svg>` thumbnail from uncompressed `<mxfile>` XML so embedded `/drawio` blocks
    /// and Inspector backlink cards render publication-grade previews even before `WKWebView` snapshots fire.
    /// When `isDark == true`, renders a harmonized `#1E1E22` dark-paper surface with dark-tinted cards and crisp light strokes/labels.
    public static func generatePreviewSVG(fromXML xml: String, isDark: Bool = false) -> String? {
        guard !xml.isEmpty else { return nil }
        let cached = AexusRenderCache.shared.cachedPreviewSVG(forXML: xml, isDark: isDark) {
            generatePreviewSVGUncached(fromXML: xml, isDark: isDark) ?? ""
        }
        return cached.isEmpty ? nil : cached
    }

    private static func generatePreviewSVGUncached(fromXML xml: String, isDark: Bool) -> String? {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return nil }
        struct ParsedBox {
            let id: String
            let title: String
            let x: Double
            let y: Double
            let w: Double
            let h: Double
            let fill: String
            let stroke: String
            let fontColor: String
        }
        final class SVGPreviewXMLDelegate: NSObject, XMLParserDelegate {
            var boxes: [ParsedBox] = []
            var edges: [(src: String, dst: String)] = []
            var omittedInvalidGeometry = false
            var finishedFirstPage = false
            var pendingId: String?
            var pendingLabel: String?
            var activeVertex: (id: String, label: String, style: String)?

            private func styleValue(_ key: String, in style: String, fallback: String, allowNone: Bool = false) -> String {
                for part in style.split(separator: ";") {
                    let kv = part.split(separator: "=", maxSplits: 1)
                    if kv.count == 2 && kv[0] == key {
                        let val = String(kv[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !val.isEmpty && (allowNone || val != "none") { return val }
                    }
                }
                return fallback
            }

            // The emitted rectangles, labels and connectors use integer coordinates.
            // Validate the full padded interval as well as the separately emitted extent.
            private func isRepresentable(origin: Double, extent: Double) -> Bool {
                Int(exactly: extent.rounded(.towardZero)) != nil
                    && Int(exactly: floor(origin - 24)) != nil
                    && Int(exactly: ceil(origin + extent + 24)) != nil
            }

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attr: [String: String] = [:]) {
                guard !finishedFirstPage else { return }
                switch elementName {
                case "UserObject", "object":
                    pendingId = attr["id"]
                    pendingLabel = attr["label"]
                case "mxCell":
                    let cid = attr["id"] ?? pendingId ?? ""
                    guard cid != "0" && cid != "1" else { return }
                    let style = attr["style"] ?? ""
                    if attr["vertex"] == "1" {
                        let rawLbl = pendingLabel ?? attr["value"] ?? ""
                        activeVertex = (cid, rawLbl, style)
                    } else if attr["edge"] == "1", let s = attr["source"], let t = attr["target"], !s.isEmpty, !t.isEmpty {
                        edges.append((s, t))
                    }
                case "mxGeometry":
                    guard let v = activeVertex, attr["relative"] != "1" else { return }
                    let x = Double(attr["x"] ?? "0") ?? 0
                    let y = Double(attr["y"] ?? "0") ?? 0
                    let w = Double(attr["width"] ?? "0") ?? 0
                    let h = Double(attr["height"] ?? "0") ?? 0
                    guard isRepresentable(origin: x, extent: w), isRepresentable(origin: y, extent: h) else {
                        omittedInvalidGeometry = true
                        return
                    }
                    guard w > 8 && h > 8 else { return }
                    let isBorderlessText = v.style.hasPrefix("text;") || v.style.contains(";text;")
                    let fill = styleValue("fillColor", in: v.style, fallback: isBorderlessText ? "none" : "#EFF6FF", allowNone: true)
                    let stroke = styleValue("strokeColor", in: v.style, fallback: isBorderlessText ? "none" : "#2563EB", allowNone: true)
                    let font = styleValue("fontColor", in: v.style, fallback: fill == "#1E293B" ? "#FFFFFF" : "#0F172A", allowNone: false)
                    let clean = DrawioLabelSanitizer.primaryNoteTitle(from: v.label)
                    boxes.append(ParsedBox(id: v.id, title: clean, x: x, y: y, w: w, h: h, fill: fill, stroke: stroke, fontColor: font))
                default:
                    break
                }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                if elementName == "mxCell" {
                    activeVertex = nil
                } else if elementName == "UserObject" || elementName == "object" {
                    pendingId = nil
                    pendingLabel = nil
                } else if elementName == "diagram" && !boxes.isEmpty {
                    finishedFirstPage = true
                }
            }
        }

        let delegate = SVGPreviewXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        guard !delegate.boxes.isEmpty else { return nil }

        let minX = (delegate.boxes.map(\.x).min() ?? 0) - 24
        let minY = (delegate.boxes.map(\.y).min() ?? 0) - 24
        let maxX = (delegate.boxes.map { $0.x + $0.w }.max() ?? 400) + 24
        let maxY = (delegate.boxes.map { $0.y + $0.h }.max() ?? 240) + 24
        // Two individually representable coordinates can be more than Int.max pixels apart.
        // SVG accepts numeric exponents, so both shapes can still be represented in that case.
        func dimension(_ distance: Double, minimum: Double) -> String {
            let pixels = max(minimum, ceil(distance))
            if let count = Int(exactly: pixels) { return String(count) }
            return String(pixels)
        }
        let vw = dimension(maxX - minX, minimum: 200)
        let vh = dimension(maxY - minY, minimum: 120)
        var boxById: [String: ParsedBox] = [:]
        var ambiguousIds = Set<String>()
        for box in delegate.boxes where !box.id.isEmpty {
            if boxById.updateValue(box, forKey: box.id) != nil { ambiguousIds.insert(box.id) }
        }
        // Keep every visible box, but avoid drawing a connector to an arbitrary duplicate.
        for id in ambiguousIds { boxById.removeValue(forKey: id) }

        let surfaceFill = isDark ? "#1E1E22" : "#FFFFFF"
        let connectorStroke = isDark ? "#94A3B8" : "#475569"

        var svgParts: [String] = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(vw)\" height=\"\(vh)\" viewBox=\"\(Int(floor(minX))) \(Int(floor(minY))) \(vw) \(vh)\">",
            "<defs><marker id=\"aexusArr\" viewBox=\"0 0 10 10\" refX=\"8\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(connectorStroke)\"/></marker></defs>",
            "<rect x=\"\(Int(floor(minX)))\" y=\"\(Int(floor(minY)))\" width=\"\(vw)\" height=\"\(vh)\" fill=\"\(surfaceFill)\"/>"
        ]

        if delegate.omittedInvalidGeometry {
            svgParts.append("<!-- Unrepresentable shape geometry omitted. -->")
        }
        if boxById.count != delegate.boxes.count {
            svgParts.append("<!-- Missing or duplicate cell IDs: ambiguous connectors omitted. -->")
        }

        for edge in delegate.edges {
            guard let s = boxById[edge.src], let t = boxById[edge.dst] else { continue }
            let sx = s.x + s.w
            let sy = s.y + s.h * 0.5
            let tx = t.x
            let ty = t.y + t.h * 0.5
            let mx = (sx + tx) * 0.5
            svgParts.append(
                "<path d=\"M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(connectorStroke)\" stroke-width=\"2\" marker-end=\"url(#aexusArr)\"/>"
            )
        }

        for b in delegate.boxes {
            let safeTitle = DrawioLabelSanitizer.escapeHTMLText(String(b.title.prefix(28)))
            let cx = Int((b.x + b.w * 0.5).rounded())
            let cy = Int((b.y + b.h * 0.5 + 4).rounded())
            let resolvedColors = isDark
                ? Self.harmonizeDarkPreviewColors(fill: b.fill, stroke: b.stroke, fontColor: b.fontColor)
                : (fill: b.fill, stroke: b.stroke, fontColor: b.fontColor)
            svgParts.append(
                "<rect x=\"\(Int(b.x))\" y=\"\(Int(b.y))\" width=\"\(Int(b.w))\" height=\"\(Int(b.h))\" rx=\"10\" fill=\"\(DrawioLabelSanitizer.escapeXMLAttribute(resolvedColors.fill))\" stroke=\"\(DrawioLabelSanitizer.escapeXMLAttribute(resolvedColors.stroke))\" stroke-width=\"2\"/>"
            )
            if !safeTitle.isEmpty {
                svgParts.append(
                    "<text x=\"\(cx)\" y=\"\(cy)\" text-anchor=\"middle\" fill=\"\(DrawioLabelSanitizer.escapeXMLAttribute(resolvedColors.fontColor))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"13\" font-weight=\"600\">\(safeTitle)</text>"
                )
            }
        }
        svgParts.append("</svg>")
        return svgParts.joined()
    }

    private static func parseRGBHex(_ raw: String) -> (r: Double, g: Double, b: Double)? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        if hex.count == 3 {
            let chars = Array(hex)
            hex = String([chars[0], chars[0], chars[1], chars[1], chars[2], chars[2]])
        }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    private static func formatRGBHex(_ r: Double, _ g: Double, _ b: Double) -> String {
        let ri = max(0, min(255, Int((r * 255.0).rounded())))
        let gi = max(0, min(255, Int((g * 255.0).rounded())))
        let bi = max(0, min(255, Int((b * 255.0).rounded())))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    private static func perceivedLuminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
    }

    private static func harmonizeDarkPreviewColors(
        fill: String,
        stroke: String,
        fontColor: String
    ) -> (fill: String, stroke: String, fontColor: String) {
        let resolvedStroke: String
        if stroke == "none" {
            resolvedStroke = "none"
        } else if let sRGB = parseRGBHex(stroke) {
            let lum = perceivedLuminance(sRGB)
            if lum < 0.18 {
                // Lift near-black strokes (#000000, #0F172A) to crisp Slate-400 on #1E1E22
                resolvedStroke = "#94A3B8"
            } else if lum < 0.55 {
                // Brighten saturated mid-tone strokes (#2563EB, #7C3AED, #059669) for crisp dark-mode contrast
                resolvedStroke = formatRGBHex(
                    sRGB.r + (1.0 - sRGB.r) * 0.34,
                    sRGB.g + (1.0 - sRGB.g) * 0.34,
                    sRGB.b + (1.0 - sRGB.b) * 0.34
                )
            } else {
                resolvedStroke = stroke
            }
        } else {
            resolvedStroke = "#60A5FA"
        }

        let resolvedFill: String
        var fillIsDark = true
        if fill == "none" {
            resolvedFill = "none"
        } else if let fRGB = parseRGBHex(fill) {
            let lum = perceivedLuminance(fRGB)
            if lum > 0.58 {
                // Convert bright white/pastel fills (#FFFFFF, #EFF6FF, etc.) into subtle dark-tinted surface cards
                let base = (r: 0.157, g: 0.165, b: 0.196) // ~#282A32
                if let accentRGB = parseRGBHex(resolvedStroke != "none" ? resolvedStroke : stroke) {
                    resolvedFill = formatRGBHex(
                        base.r * 0.82 + accentRGB.r * 0.18,
                        base.g * 0.82 + accentRGB.g * 0.18,
                        base.b * 0.82 + accentRGB.b * 0.18
                    )
                } else {
                    resolvedFill = "#282A32"
                }
            } else {
                resolvedFill = fill
                fillIsDark = lum < 0.50
            }
        } else {
            resolvedFill = "#282A32"
        }

        let resolvedFont: String
        if let tRGB = parseRGBHex(fontColor) {
            if fillIsDark && perceivedLuminance(tRGB) < 0.62 {
                resolvedFont = "#F1F5F9"
            } else {
                resolvedFont = fontColor
            }
        } else {
            resolvedFont = "#F1F5F9"
        }

        return (resolvedFill, resolvedStroke, resolvedFont)
    }
}
