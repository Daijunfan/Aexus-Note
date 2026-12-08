import Foundation
import CoreGraphics

// MARK: - Publication-Grade Draw.io Template Gallery & Bi-Directional Note/Folder Compiler

public enum DrawioFlowDirection: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case leftToRight = "LR"
    case topToBottom = "TB"

    public var id: String { rawValue }
    public var displayName: String { self == .leftToRight ? "Left → Right (LR)" : "Top → Bottom (TB)" }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self).trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw {
        case "LR", "leftToRight", "lr": self = .leftToRight
        case "TB", "topToBottom", "tb": self = .topToBottom
        default: throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid DrawioFlowDirection value: \(raw)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum DrawioBuiltInTemplate: String, CaseIterable, Identifiable, Sendable {
    case blankCanvas, scientificPipeline, multiAgentDAG, layeredSystemArchitecture, researchPaperMethodology, swimlaneProtocol

    public var id: String { rawValue }
    public var title: String { meta.title }
    public var subtitle: String { meta.subtitle }
    public var icon: String { meta.icon }
    public var accentHex: String { meta.accentHex }

    private var meta: (title: String, subtitle: String, icon: String, accentHex: String) {
        switch self {
        case .blankCanvas: return ("Blank Canvas", "Clean infinite Aexus Pad canvas with 1:1 Note binding", "square.dashed", "#F08705")
        case .scientificPipeline: return ("Scientific Paper Pipeline (MathJax)", "Publication-ready figure with LaTeX equations & stage modules", "function", "#2563EB")
        case .multiAgentDAG: return ("Multi-Agent Orchestrator DAG", "Planner → Parallel Workers → Verifier closed-loop DAG", "point.3.connected.trianglepath.dotted", "#7C3AED")
        case .layeredSystemArchitecture: return ("Layered System Architecture", "Presentation, Core Engine, and Storage layers", "square.3.layers.3d", "#0D9488")
        case .researchPaperMethodology: return ("Research Methodology & Ablation", "Problem formulation, core inovasi, and evaluation matrix", "sparkles.rectangle.stack", "#EA580C")
        case .swimlaneProtocol: return ("Cross-Module Swimlane Flow", "Multi-actor swimlanes with orthogonal message routing", "rectangle.split.3x1", "#0284C7")
        }
    }
}

/// Spec for a generated node before XML serialization (supports optional pre-bound `noteId`).
public struct DrawioGeneratedNodeSpec: Sendable {
    public var cellId, label, style: String
    public var noteId: UUID?
    public var x, y, width, height: Double

    public init(cellId: String, label: String, noteId: UUID? = nil, x: Double, y: Double, width: Double, height: Double, style: String) {
        self.cellId = cellId; self.label = label; self.noteId = noteId
        self.x = x; self.y = y; self.width = width; self.height = height; self.style = style
    }
}

public struct DrawioGeneratedEdgeSpec: Sendable {
    public var cellId, sourceCellId, targetCellId, label, style: String

    public init(cellId: String, sourceCellId: String, targetCellId: String, label: String = "", style: String = DrawioCompilerEngine.defaultEdgeStyle) {
        self.cellId = cellId; self.sourceCellId = sourceCellId; self.targetCellId = targetCellId; self.label = label; self.style = style
    }
}

/// Bi-directional compiler transforming Notes/Folders <-> Draw.io `<mxfile>` diagrams and synthesizing topological specs.
public enum DrawioCompilerEngine {
    public static let defaultEdgeStyle =
        "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=#475569;strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;"

    private static let palette: [(fill: String, stroke: String, text: String)] = [
        ("#EFF6FF", "#2563EB", "#1E3A8A"), ("#F5F3FF", "#7C3AED", "#4C1D95"), ("#ECFDF5", "#059669", "#064E3B"),
        ("#FFF7ED", "#EA580C", "#7C2D12"), ("#FDF2F8", "#DB2777", "#831843"), ("#F0FDFA", "#0D9488", "#134E4A")
    ]
    private typealias TemplateModule = (id: String, title: String, label: String, body: String, x: Double, y: Double, w: Double, h: Double, fill: String, stroke: String)
    private typealias TemplateEdge = (id: String, src: String, dst: String, label: String)

    // MARK: - 1. Folder / Multi-Note Knowledge Subgraph -> Draw.io XML

    public static func compileNotesSubgraphToXML(
        notes rawNotes: [Note],
        links: [NoteLink],
        diagramTitle: String,
        direction: DrawioFlowDirection = .leftToRight
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        let notes = rawNotes.filter { !$0.isDeleted }
        guard !notes.isEmpty else { return (DrawioDiagram.blankXML(title: diagramTitle), [], 0) }

        let validIds = Set(notes.map(\.id))
        let validLinks = links.filter { $0.sourceNoteId != $0.targetNoteId && validIds.contains($0.sourceNoteId) && validIds.contains($0.targetNoteId) }

        var inDegree = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, 0) })
        var outgoing: [UUID: [UUID]] = [:]
        for link in validLinks {
            outgoing[link.sourceNoteId, default: []].append(link.targetNoteId)
            inDegree[link.targetNoteId, default: 0] += 1
        }

        var rankById: [UUID: Int] = [:]
        var queue = notes.filter { (inDegree[$0.id] ?? 0) == 0 }.sorted { $0.sortOrder < $1.sortOrder }.map(\.id)
        if queue.isEmpty, let first = notes.first { queue.append(first.id) }

        var visited = Set<UUID>()
        var qIdx = 0
        while qIdx < queue.count {
            let cur = queue[qIdx]; qIdx += 1
            guard visited.insert(cur).inserted else { continue }
            let r = rankById[cur] ?? 0
            rankById[cur] = r
            for next in outgoing[cur] ?? [] {
                if !visited.contains(next) { rankById[next] = max(rankById[next] ?? 0, r + 1) }
                inDegree[next, default: 1] -= 1
                if (inDegree[next] ?? 0) <= 0 && !visited.contains(next) { queue.append(next) }
            }
        }
        for note in notes where rankById[note.id] == nil { rankById[note.id] = 0 }

        let columns = Dictionary(grouping: notes, by: { rankById[$0.id] ?? 0 })
        let cardW = 220.0, cardH = 84.0, startX = 80.0, startY = 80.0
        var nodeSpecs: [DrawioGeneratedNodeSpec] = []
        var cellIdByNoteId: [UUID: String] = [:]
        var bindingTuples: [(cellId: String, label: String, noteId: UUID)] = []

        for (colIdx, rank) in columns.keys.sorted().enumerated() {
            let colNotes = (columns[rank] ?? []).sorted {
                if $0.isPinned != $1.isPinned { return $0.isPinned && !$1.isPinned }
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.updatedAt > $1.updatedAt
            }
            for (rowIdx, note) in colNotes.enumerated() {
                let cellId = "note_\(note.id.uuidString.prefix(8))_\(colIdx)_\(rowIdx)"
                cellIdByNoteId[note.id] = cellId
                let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanTitle = trimmed.isEmpty ? "Untitled Note" : trimmed
                let swatch = palette[(colIdx + rowIdx) % palette.count]
                let stats = countChecklist(in: note.document)
                var meta: [String] = []
                if stats.total > 0 { meta.append("✓ \(stats.done)/\(stats.total)") }
                if !note.tags.isEmpty { meta.append(note.tags.prefix(2).map { "#\($0)" }.joined(separator: " ")) }
                if note.hasMath { meta.append("∑ Math") }

                let escTitle = DrawioLabelSanitizer.escapeHTMLText(cleanTitle)
                let htmlLabel = meta.isEmpty ? "<b>\(escTitle)</b>"
                    : "<b>\(escTitle)</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;font-size:11px;color:#64748B;\">\(DrawioLabelSanitizer.escapeHTMLText(meta.joined(separator: " · ")))</div>"
                let (x, y) = direction == .leftToRight
                    ? (startX + Double(colIdx) * (cardW + 110.0), startY + Double(rowIdx) * (cardH + 42.0))
                    : (startX + Double(rowIdx) * (cardW + 64.0), startY + Double(colIdx) * (cardH + 88.0))
                let style = "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=\(swatch.fill);strokeColor=\(swatch.stroke);fontColor=\(swatch.text);strokeWidth=2;fontSize=14;fontFamily=PingFang SC;spacing=10;"
                nodeSpecs.append(DrawioGeneratedNodeSpec(cellId: cellId, label: htmlLabel, noteId: note.id, x: x, y: y, width: cardW, height: cardH, style: style))
                bindingTuples.append((cellId, cleanTitle, note.id))
            }
        }

        let exitEntry = direction == .leftToRight
            ? "exitX=1;exitY=0.5;exitDx=0;exitDy=0;entryX=0;entryY=0.5;entryDx=0;entryDy=0;"
            : "exitX=0.5;exitY=1;exitDx=0;exitDy=0;entryX=0.5;entryY=0;entryDx=0;entryDy=0;"
        let edgeSpecs: [DrawioGeneratedEdgeSpec] = validLinks.enumerated().compactMap { idx, link in
            guard let src = cellIdByNoteId[link.sourceNoteId], let dst = cellIdByNoteId[link.targetNoteId] else { return nil }
            return DrawioGeneratedEdgeSpec(cellId: "edge_\(idx)", sourceCellId: src, targetCellId: dst, label: "", style: defaultEdgeStyle + exitEntry)
        }
        return (buildMxFileXML(pageName: diagramTitle, nodes: nodeSpecs, edges: edgeSpecs), bindingTuples, edgeSpecs.count)
    }

    // MARK: - 2. Single Note Outline / Hierarchy -> Structured Draw.io Diagram

    public static func compileSingleNoteStructureToXML(
        note: Note,
        direction: DrawioFlowDirection = .leftToRight,
        childNoteIdsByParagraphId: [UUID: UUID] = [:]
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rootTitle = trimmed.isEmpty ? "Untitled Note" : trimmed

        struct OutlineNode {
            let id: String; let paragraphId: UUID?; let label: String; let level: Int; let isMath: Bool
            var children: [OutlineNode] = []
        }

        var root = OutlineNode(id: "root_0", paragraphId: nil, label: rootTitle, level: 0, isMath: false)
        var currentH1Index: Int?
        var nodeCounter = 1
        var skippedTitle = false

        func appendToCurrent(_ child: OutlineNode, maxInH1: Int? = nil, maxInRoot: Int? = nil) {
            if let hIdx = currentH1Index {
                if maxInH1 == nil || root.children[hIdx].children.count < maxInH1! { root.children[hIdx].children.append(child) }
            } else if maxInRoot == nil || root.children.count < maxInRoot! {
                root.children.append(child)
            }
        }

        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for p in paragraphs {
                    let text = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if !skippedTitle && (p.style == .title || text.caseInsensitiveCompare(rootTitle) == .orderedSame) {
                        skippedTitle = true; continue
                    }
                    let cid = "sec_\(nodeCounter)"; nodeCounter += 1
                    switch p.style {
                    case .title, .heading:
                        root.children.append(OutlineNode(id: cid, paragraphId: p.id, label: text, level: 1, isMath: false))
                        currentH1Index = root.children.count - 1
                    case .subheading:
                        appendToCurrent(OutlineNode(id: cid, paragraphId: p.id, label: text, level: 2, isMath: false))
                    case .checklist, .bulletList, .numberedList, .dashedList:
                        let prefix = p.style == .checklist ? (p.isChecked ? "☑ " : "☐ ") : "• "
                        appendToCurrent(OutlineNode(id: cid, paragraphId: p.id, label: prefix + String(text.prefix(48)), level: 2, isMath: false), maxInH1: 8, maxInRoot: 12)
                    default:
                        if root.children.isEmpty && nodeCounter <= 8 {
                            root.children.append(OutlineNode(id: cid, paragraphId: p.id, label: String(text.prefix(52)), level: 1, isMath: false))
                        }
                    }
                }
            case .latex(_, let expr):
                let trimmedExpr = expr.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedExpr.isEmpty else { continue }
                let cid = "math_\(nodeCounter)"; nodeCounter += 1
                appendToCurrent(OutlineNode(id: cid, paragraphId: segment.id, label: "$$\(trimmedExpr)$$", level: 2, isMath: true))
            default: break
            }
        }

        var nodes: [DrawioGeneratedNodeSpec] = []
        var edges: [DrawioGeneratedEdgeSpec] = []
        var bindings: [(cellId: String, label: String, noteId: UUID)] = []
        var leafCursor = 0.0
        let levelSpacing = direction == .leftToRight ? 300.0 : 160.0
        let siblingStep = direction == .leftToRight ? 96.0 : 240.0
        let exitEntry = direction == .leftToRight ? "exitX=1;exitY=0.5;entryX=0;entryY=0.5;" : "exitX=0.5;exitY=1;entryX=0.5;entryY=0;"

        @discardableResult
        func place(_ item: OutlineNode, depth: Int) -> Double {
            let centerPos: Double
            if item.children.isEmpty {
                centerPos = 80.0 + leafCursor * siblingStep; leafCursor += 1.0
            } else {
                let childCenters = item.children.map { child -> Double in
                    let cPos = place(child, depth: depth + 1)
                    edges.append(DrawioGeneratedEdgeSpec(cellId: "e_\(item.id)_\(child.id)", sourceCellId: item.id, targetCellId: child.id, style: defaultEdgeStyle + exitEntry))
                    return cPos
                }
                centerPos = ((childCenters.first ?? 80.0) + (childCenters.last ?? 80.0)) * 0.5
            }

            let w = depth == 0 ? 230.0 : (depth == 1 ? 210.0 : 196.0)
            let h = item.isMath ? 74.0 : (depth == 0 ? 78.0 : 62.0)
            let x = direction == .leftToRight ? (80.0 + Double(depth) * levelSpacing) : (centerPos - w * 0.5)
            let y = direction == .leftToRight ? (centerPos - h * 0.5) : (80.0 + Double(depth) * levelSpacing)
            let swatch = palette[depth % palette.count]
            let style = depth == 0
                ? "rounded=1;arcSize=16;whiteSpace=wrap;html=1;fillColor=#1E293B;strokeColor=#0F172A;fontColor=#FFFFFF;fontStyle=1;fontSize=15;fontFamily=PingFang SC;strokeWidth=2;"
                : "rounded=1;arcSize=12;whiteSpace=wrap;html=1;fillColor=\(swatch.fill);strokeColor=\(swatch.stroke);fontColor=\(swatch.text);fontStyle=\(depth == 1 ? 1 : 0);fontSize=13;fontFamily=PingFang SC;strokeWidth=1.75;"
            let boundId: UUID? = depth == 0 ? note.id : item.paragraphId.flatMap { childNoteIdsByParagraphId[$0] }
            let displayLabel = item.isMath ? item.label : DrawioLabelSanitizer.escapeHTMLText(item.label)
            nodes.append(DrawioGeneratedNodeSpec(cellId: item.id, label: displayLabel, noteId: boundId, x: x, y: max(40.0, y), width: w, height: h, style: style))
            if let boundId { bindings.append((item.id, DrawioLabelSanitizer.plainTitle(from: item.label), boundId)) }
            return centerPos
        }

        _ = place(root, depth: 0)
        return (buildMxFileXML(pageName: rootTitle, nodes: nodes, edges: edges), bindings, edges.count)
    }

    // MARK: - 3. Reverse Compiler: Draw.io Topological Graph -> Synthesis Specification Note

    public static func compileDiagramToSynthesisDocument(
        diagram: DrawioDiagram,
        bindings: [DrawioNodeBinding],
        directedEdges: [DrawioDirectedNoteEdge],
        notesById: [UUID: Note],
        unlockedNoteIds: Set<UUID>? = nil
    ) -> NoteDocument {
        func isReadable(_ note: Note) -> Bool { !note.isLocked || unlockedNoteIds?.contains(note.id) == true }
        let effectiveEdges = directedEdges.isEmpty ? extractDirectedEdges(fromXML: diagram.xmlContent) : directedEdges

        var uniqueNoteIds: [UUID] = []
        var seen = Set<UUID>()
        for b in bindings {
            if let note = notesById[b.noteId], !note.isDeleted, seen.insert(b.noteId).inserted { uniqueNoteIds.append(b.noteId) }
        }
        let activeEdges = effectiveEdges.filter { seen.contains($0.sourceNoteId) && seen.contains($0.targetNoteId) && $0.sourceNoteId != $0.targetNoteId }

        var inDegree = Dictionary(uniqueKeysWithValues: uniqueNoteIds.map { ($0, 0) })
        var outgoing: [UUID: [(target: UUID, label: String)]] = [:]
        for edge in activeEdges {
            outgoing[edge.sourceNoteId, default: []].append((edge.targetNoteId, edge.label))
            inDegree[edge.targetNoteId, default: 0] += 1
        }

        var orderedIds: [UUID] = []
        var queue = uniqueNoteIds.filter { (inDegree[$0] ?? 0) == 0 }
        var visited = Set<UUID>()
        var qIdx = 0
        while qIdx < queue.count {
            let curr = queue[qIdx]; qIdx += 1
            guard visited.insert(curr).inserted else { continue }
            orderedIds.append(curr)
            for (dst, _) in outgoing[curr] ?? [] {
                inDegree[dst, default: 1] -= 1
                if (inDegree[dst] ?? 0) <= 0 && !visited.contains(dst) { queue.append(dst) }
            }
        }
        orderedIds.append(contentsOf: uniqueNoteIds.filter { !visited.contains($0) })

        var totalChecklist = 0, doneChecklist = 0
        for id in orderedIds {
            if let n = notesById[id], !n.isDeleted, isReadable(n) {
                let c = countChecklist(in: n.document); totalChecklist += c.total; doneChecklist += c.done
            }
        }

        let summaryText = "Compiled from Aexus Pad diagram \"\(diagram.title)\" · \(orderedIds.count) linked module notes · \(activeEdges.count) flow connections"
            + (totalChecklist > 0 ? " · Tasks \(doneChecklist)/\(totalChecklist) completed." : ".")
        var segments: [DocumentSegment] = [.richText(id: UUID(), paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "\(diagram.title) — Architecture Synthesis")]),
            RichParagraph(style: .blockQuote, runs: [TextRun(text: summaryText, isItalic: true)])
        ])]

        if !orderedIds.isEmpty {
            var rows: [[String]] = [["Order", "Module / Node", "Page", "Tasks", "Downstream"]]
            for (idx, nid) in orderedIds.enumerated() {
                guard let note = notesById[nid], !note.isDeleted else { continue }
                let pageName = bindings.first(where: { $0.noteId == nid })?.pageName ?? "Page-1"
                let taskStr: String = !isReadable(note) ? "Locked" : {
                    let c = countChecklist(in: note.document); return c.total > 0 ? "\(c.done)/\(c.total)" : "—"
                }()
                let downTitles = (outgoing[nid] ?? []).compactMap { pair -> String? in
                    guard let dst = notesById[pair.target], !dst.isDeleted else { return nil }
                    return dst.title.isEmpty ? "Untitled" : dst.title
                }
                rows.append(["\(idx + 1)", note.title.isEmpty ? "Untitled Note" : note.title, pageName, taskStr, downTitles.isEmpty ? "Terminal" : downTitles.joined(separator: ", ")])
            }
            segments.append(.table(id: UUID(), data: TableData(rows: rows, hasHeaderRow: true)))
        }

        var bodyParagraphs: [RichParagraph] = []
        for (idx, nid) in orderedIds.enumerated() {
            guard let note = notesById[nid], !note.isDeleted, isReadable(note) else { continue }
            let trimmed = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTitle = trimmed.isEmpty ? "Untitled Module" : trimmed
            bodyParagraphs.append(RichParagraph(style: .heading, runs: [
                TextRun(text: "\(idx + 1). ", isBold: true),
                TextRun(text: cleanTitle, isBold: true, link: .note(noteId: note.id, title: cleanTitle))
            ]))
            if !note.tags.isEmpty {
                bodyParagraphs.append(RichParagraph(style: .body, runs: note.tags.map { TextRun(text: "#\($0) ", tagName: $0) }))
            }
            let snippet = note.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if !snippet.isEmpty { bodyParagraphs.append(RichParagraph(style: .body, runs: [TextRun(text: snippet)])) }
            for seg in note.document.segments {
                if case .richText(_, let noteParas) = seg {
                    for p in noteParas where p.style == .checklist {
                        let itemText = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !itemText.isEmpty { bodyParagraphs.append(RichParagraph(style: .checklist, runs: [TextRun(text: itemText)], isChecked: p.isChecked)) }
                    }
                }
            }
            let down = outgoing[nid] ?? []
            if !down.isEmpty {
                var runs: [TextRun] = [TextRun(text: "Flows into: ", isBold: true)]
                for (dIdx, edgeItem) in down.enumerated() {
                    guard let dst = notesById[edgeItem.target] else { continue }
                    let dstTitle = dst.title.isEmpty ? "Untitled" : dst.title
                    if dIdx > 0 { runs.append(TextRun(text: "  ·  ")) }
                    runs.append(TextRun(text: dstTitle, link: .note(noteId: dst.id, title: dstTitle)))
                }
                bodyParagraphs.append(RichParagraph(style: .body, runs: runs))
            }
        }
        if bodyParagraphs.isEmpty { bodyParagraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "")])) }
        segments.append(.richText(id: UUID(), paragraphs: bodyParagraphs))
        return NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    // MARK: - 4. Publication-Grade Built-In Template Generator

    public static func buildTemplateXML(
        template: DrawioBuiltInTemplate,
        noteIdProvider: (_ moduleTitle: String, _ defaultBody: String) -> UUID?
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        let spec: (pageName: String, modules: [TemplateModule], edges: [TemplateEdge])
        switch template {
        case .blankCanvas:
            return (DrawioDiagram.blankXML(title: "Page-1"), [], 0)
        case .scientificPipeline:
            spec = ("Scientific Pipeline", [
                ("s1", "Data Ingestion & Representation", "<b>Data Ingestion &amp; Representation</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathcal{X} \\in \\mathbb{R}^{B \\times T \\times D}$$</div>", "Raw multimodal corpus preprocessing, tokenization, and tensor normalization.", 70, 170, 220, 96, "#EFF6FF", "#2563EB"),
                ("s2", "Backbone Encoder", "<b>Backbone Encoder</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathbf{Z} = f_{\\theta}(\\mathcal{X})$$</div>", "Hierarchical representation extraction and cross-attention conditioning.", 370, 170, 220, 96, "#F5F3FF", "#7C3AED"),
                ("s3", "Constraint & Policy Head", "<b>Constraint &amp; Policy Head</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\\mathcal{L}_{total} = \\mathcal{L}_{task} + \\lambda \\mathcal{L}_{reg}$$</div>", "Objective optimization, reward shaping, and gradient regularization.", 670, 170, 240, 96, "#ECFDF5", "#059669"),
                ("s4", "Evaluation & Benchmarks", "<b>Evaluation &amp; Benchmarks</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;font-size:11px;color:#64748B;\">SOTA · Ablation · Latency</div>", "Benchmark datasets, ablation matrix, and statistical significance metrics.", 990, 170, 210, 96, "#FFF7ED", "#EA580C")
            ], [("e1", "s1", "s2", ""), ("e2", "s2", "s3", ""), ("e3", "s3", "s4", "")])
        case .multiAgentDAG:
            spec = ("Multi-Agent DAG", [
                ("m1", "Orchestrator & Task Planner", "<b>Orchestrator</b><br><font style=\"font-size:11px;\" color=\"#64748B\">Task Decomposition &amp; Specs</font>", "Decomposes high-level user goals into isolated worker contracts and acceptance criteria.", 80, 210, 210, 84, "#1E293B", "#0F172A"),
                ("m2", "Worker Peer A (Core Engine)", "<b>Worker Peer A</b><br><font style=\"font-size:11px;\">Storage &amp; Schema</font>", "Clean-context worker responsible for SQLite WAL schema and repository layer.", 390, 80, 210, 78, "#EFF6FF", "#2563EB"),
                ("m3", "Worker Peer B (UI & Bridge)", "<b>Worker Peer B</b><br><font style=\"font-size:11px;\">120Hz Canvas &amp; Bridge</font>", "Clean-context worker responsible for native macOS UI and WKWebView bridge.", 390, 213, 210, 78, "#F5F3FF", "#7C3AED"),
                ("m4", "Worker Peer C (Test Suite)", "<b>Worker Peer C</b><br><font style=\"font-size:11px;\">Regression &amp; Stress</font>", "Clean-context worker writing deterministic unit and integration tests.", 390, 346, 210, 78, "#F0FDFA", "#0D9488"),
                ("m5", "Strict Multi-Round Auditor", "<b>Verification Gate</b><br><font style=\"font-size:11px;\">3-Round Closed-Loop Audit</font>", "Validates deliverables against every acceptance criterion; rolls back on any defect.", 710, 210, 220, 84, "#FFF7ED", "#EA580C")
            ], [("e1", "m1", "m2", "dispatch"), ("e2", "m1", "m3", "dispatch"), ("e3", "m1", "m4", "dispatch"), ("e4", "m2", "m5", "artifact"), ("e5", "m3", "m5", "artifact"), ("e6", "m4", "m5", "artifact")])
        case .layeredSystemArchitecture:
            spec = ("System Architecture", [
                ("l1", "Presentation Shell (SwiftUI + AppKit)", "<b>Presentation Layer</b><br><font style=\"font-size:11px;\">Activity Rail · Split Studio · 120Hz Canvas</font>", "Top-level macOS window ergonomics, keyboard routing, and theme tokens.", 240, 70, 340, 76, "#EFF6FF", "#2563EB"),
                ("l2", "Domain & Fusion Engine", "<b>Domain &amp; Bi-Compiler Engine</b><br><font style=\"font-size:11px;\">1:1 Node-Note Sync · Topological Compiler</font>", "Bidirectional synchronization state machine between Aexus Pad cells and Aexus Notes.", 240, 200, 340, 76, "#F5F3FF", "#7C3AED"),
                ("l3", "SQLite3 WAL & FTS5 Persistence", "<b>Storage &amp; Index Layer</b><br><font style=\"font-size:11px;\">SQLite3 WAL · FTS5 · .aexusbackup</font>", "ACID persistence, reverse backlink index, and zero-data-loss atomic backups.", 240, 330, 340, 76, "#ECFDF5", "#059669")
            ], [("e1", "l1", "l2", ""), ("e2", "l2", "l3", "")])
        case .researchPaperMethodology:
            spec = ("Paper Methodology", [
                ("r1", "Research Bottleneck & Hypothesis", "<b>1. Bottleneck &amp; Hypothesis</b>", "Core failure modes of prior work and our falsifiable core hypothesis.", 80, 180, 220, 78, "#FFF1F2", "#E11D48"),
                ("r2", "Core Mechanism Design", "<b>2. Proposed Mechanism</b>", "Mathematical formulation, architectural novelty, and complexity bounds.", 380, 100, 230, 78, "#EFF6FF", "#2563EB"),
                ("r3", "Theoretical Guarantees", "<b>3. Theoretical Analysis</b>", "Convergence, invariance, or overhead bounds supporting the method.", 380, 260, 230, 78, "#F5F3FF", "#7C3AED"),
                ("r4", "Experiments & Ablation Matrix", "<b>4. Experiments &amp; Ablations</b>", "Main comparison table, component ablations, and visualization case studies.", 700, 180, 230, 78, "#ECFDF5", "#059669")
            ], [("e1", "r1", "r2", ""), ("e2", "r1", "r3", ""), ("e3", "r2", "r4", ""), ("e4", "r3", "r4", "")])
        case .swimlaneProtocol:
            spec = ("Protocol Flow", [
                ("p1", "Client Request & Auth", "<b>Client Initiator</b>", "Constructs signed request payload and validates local preconditions.", 90, 140, 200, 76, "#EFF6FF", "#2563EB"),
                ("p2", "Gateway Router & Rate Limiter", "<b>Gateway Router</b>", "Dispatches traffic, enforces quotas, and attaches trace context.", 390, 140, 200, 76, "#F0FDFA", "#0D9488"),
                ("p3", "Execution Worker & Commit", "<b>Execution Worker</b>", "Executes idempotent state mutation and emits completion event.", 690, 140, 200, 76, "#ECFDF5", "#059669")
            ], [("e1", "p1", "p2", "RPC"), ("e2", "p2", "p3", "Commit")])
        }
        return instantiateModules(pageName: spec.pageName, modules: spec.modules, edges: spec.edges, noteIdProvider: noteIdProvider)
    }

    // MARK: - Helpers

    /// Pure-Swift uncompressed Draw.io `<mxfile>` XML directed edge extractor across all pages.
    public static func extractDirectedEdges(fromXML xml: String) -> [DrawioDirectedNoteEdge] {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return [] }
        final class MxFileEdgeParser: NSObject, XMLParserDelegate {
            var noteByCellId: [String: UUID] = [:]
            var rawEdges: [(src: String, dst: String, label: String)] = []
            var pending: (id: String?, noteId: UUID?, label: String) = (nil, nil, "")
            var collected: [DrawioDirectedNoteEdge] = []
            var seen = Set<DrawioDirectedNoteEdge>()

            private func flushPage() {
                for raw in rawEdges {
                    guard let sNote = noteByCellId[raw.src], let tNote = noteByCellId[raw.dst], sNote != tNote else { continue }
                    let edge = DrawioDirectedNoteEdge(sourceNoteId: sNote, targetNoteId: tNote, label: DrawioLabelSanitizer.plainTitle(from: raw.label))
                    if seen.insert(edge).inserted { collected.append(edge) }
                }
                noteByCellId.removeAll(keepingCapacity: true)
                rawEdges.removeAll(keepingCapacity: true)
            }

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attr: [String: String] = [:]) {
                switch elementName {
                case "diagram": flushPage()
                case "UserObject", "object":
                    pending = (attr["id"], attr["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }, attr["label"] ?? "")
                case "mxCell":
                    if attr["vertex"] == "1" {
                        if let cid = attr["id"] ?? pending.id, let nid = pending.noteId ?? attr["aexusNoteId"].flatMap(UUID.init(uuidString:)) {
                            noteByCellId[cid] = nid
                        }
                    } else if attr["edge"] == "1", let src = attr["source"], let dst = attr["target"], !src.isEmpty, !dst.isEmpty {
                        rawEdges.append((src, dst, pending.label.isEmpty ? (attr["value"] ?? "") : pending.label))
                    }
                default: break
                }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                if elementName == "UserObject" || elementName == "object" { pending = (nil, nil, "") }
                else if elementName == "diagram" || elementName == "mxfile" { flushPage() }
            }
        }
        let delegate = MxFileEdgeParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.collected
    }

    public static func countChecklist(in document: NoteDocument) -> (done: Int, total: Int) {
        var done = 0, total = 0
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
        modules: [TemplateModule],
        edges: [TemplateEdge],
        noteIdProvider: (_ moduleTitle: String, _ defaultBody: String) -> UUID?
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int) {
        var nodeSpecs: [DrawioGeneratedNodeSpec] = []
        var bindings: [(cellId: String, label: String, noteId: UUID)] = []
        for m in modules {
            let noteId = noteIdProvider(m.title, m.body)
            let fontColor = m.fill == "#1E293B" ? "#FFFFFF" : "#0F172A"
            let style = "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=\(m.fill);strokeColor=\(m.stroke);fontColor=\(fontColor);strokeWidth=2;fontSize=13;fontFamily=PingFang SC;spacing=8;"
            nodeSpecs.append(DrawioGeneratedNodeSpec(cellId: m.id, label: m.label, noteId: noteId, x: m.x, y: m.y, width: m.w, height: m.h, style: style))
            if let noteId { bindings.append((m.id, m.title, noteId)) }
        }
        let edgeSpecs = edges.map { DrawioGeneratedEdgeSpec(cellId: $0.id, sourceCellId: $0.src, targetCellId: $0.dst, label: $0.label, style: defaultEdgeStyle) }
        return (buildMxFileXML(pageName: pageName, nodes: nodeSpecs, edges: edgeSpecs), bindings, edgeSpecs.count)
    }

    public static func buildMxFileXML(
        pageName: String,
        pageId: String = "page-1",
        nodes: [DrawioGeneratedNodeSpec],
        edges: [DrawioGeneratedEdgeSpec]
    ) -> String {
        func esc(_ s: String) -> String { DrawioLabelSanitizer.escapeXMLAttribute(s) }
        var cellLines = ["        <mxCell id=\"0\" />", "        <mxCell id=\"1\" parent=\"0\" />"]
        for n in nodes {
            let cid = esc(n.cellId), lbl = esc(n.label), st = esc(n.style)
            let geom = "<mxGeometry x=\"\(Int(n.x.rounded()))\" y=\"\(Int(n.y.rounded()))\" width=\"\(Int(n.width.rounded()))\" height=\"\(Int(n.height.rounded()))\" as=\"geometry\" />"
            if let noteId = n.noteId {
                cellLines.append("        <UserObject label=\"\(lbl)\" aexusNoteId=\"\(noteId.uuidString)\" id=\"\(cid)\">\n          <mxCell style=\"\(st)\" vertex=\"1\" parent=\"1\">\n            \(geom)\n          </mxCell>\n        </UserObject>")
            } else {
                cellLines.append("        <mxCell id=\"\(cid)\" value=\"\(lbl)\" style=\"\(st)\" vertex=\"1\" parent=\"1\">\n          \(geom)\n        </mxCell>")
            }
        }
        for e in edges {
            cellLines.append("        <mxCell id=\"\(esc(e.cellId))\" value=\"\(esc(e.label))\" style=\"\(esc(e.style))\" edge=\"1\" parent=\"1\" source=\"\(esc(e.sourceCellId))\" target=\"\(esc(e.targetCellId))\">\n          <mxGeometry relative=\"1\" as=\"geometry\" />\n        </mxCell>")
        }
        return """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
          <diagram id="\(esc(pageId.isEmpty ? "page-1" : pageId))" name="\(esc(pageName.isEmpty ? "Page-1" : pageName))">
            <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1800" pageHeight="1100" math="1" shadow="0">
              <root>
        \(cellLines.joined(separator: "\n"))
              </root>
            </mxGraphModel>
          </diagram>
        </mxfile>
        """
    }

    public static func generatePreviewSVG(fromXML xml: String, isDark: Bool = false) -> String? {
        guard !xml.isEmpty else { return nil }
        let cached = AexusRenderCache.shared.cachedPreviewSVG(forXML: xml, isDark: isDark) {
            generatePreviewSVGUncached(fromXML: xml, isDark: isDark) ?? ""
        }
        return cached.isEmpty ? nil : cached
    }

    private static func generatePreviewSVGUncached(fromXML xml: String, isDark: Bool) -> String? {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return nil }
        struct ParsedBox { let id, title, fill, stroke, fontColor: String; let x, y, w, h: Double }
        final class SVGPreviewXMLDelegate: NSObject, XMLParserDelegate {
            var boxes: [ParsedBox] = []
            var edges: [(src: String, dst: String)] = []
            var omittedInvalidGeometry = false
            var finishedFirstPage = false
            var pendingId, pendingLabel: String?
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

            private func isRepresentable(origin: Double, extent: Double) -> Bool {
                Int(exactly: extent.rounded(.towardZero)) != nil && Int(exactly: floor(origin - 24)) != nil && Int(exactly: ceil(origin + extent + 24)) != nil
            }

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attr: [String: String] = [:]) {
                guard !finishedFirstPage else { return }
                switch elementName {
                case "UserObject", "object":
                    pendingId = attr["id"]; pendingLabel = attr["label"]
                case "mxCell":
                    let cid = attr["id"] ?? pendingId ?? ""
                    guard cid != "0" && cid != "1" else { return }
                    if attr["vertex"] == "1" {
                        activeVertex = (cid, pendingLabel ?? attr["value"] ?? "", attr["style"] ?? "")
                    } else if attr["edge"] == "1", let s = attr["source"], let t = attr["target"], !s.isEmpty, !t.isEmpty {
                        edges.append((s, t))
                    }
                case "mxGeometry":
                    guard let v = activeVertex, attr["relative"] != "1" else { return }
                    let x = Double(attr["x"] ?? "0") ?? 0, y = Double(attr["y"] ?? "0") ?? 0
                    let w = Double(attr["width"] ?? "0") ?? 0, h = Double(attr["height"] ?? "0") ?? 0
                    guard isRepresentable(origin: x, extent: w), isRepresentable(origin: y, extent: h) else { omittedInvalidGeometry = true; return }
                    guard w > 8 && h > 8 else { return }
                    let borderless = v.style.hasPrefix("text;") || v.style.contains(";text;")
                    let fill = styleValue("fillColor", in: v.style, fallback: borderless ? "none" : "#EFF6FF", allowNone: true)
                    let stroke = styleValue("strokeColor", in: v.style, fallback: borderless ? "none" : "#2563EB", allowNone: true)
                    let font = styleValue("fontColor", in: v.style, fallback: fill == "#1E293B" ? "#FFFFFF" : "#0F172A")
                    boxes.append(ParsedBox(id: v.id, title: DrawioLabelSanitizer.primaryNoteTitle(from: v.label), fill: fill, stroke: stroke, fontColor: font, x: x, y: y, w: w, h: h))
                default: break
                }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                if elementName == "mxCell" { activeVertex = nil }
                else if elementName == "UserObject" || elementName == "object" { pendingId = nil; pendingLabel = nil }
                else if elementName == "diagram" && !boxes.isEmpty { finishedFirstPage = true }
            }
        }

        let delegate = SVGPreviewXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        guard !delegate.boxes.isEmpty else { return nil }

        let minX = (delegate.boxes.map(\.x).min() ?? 0) - 24, minY = (delegate.boxes.map(\.y).min() ?? 0) - 24
        let maxX = (delegate.boxes.map { $0.x + $0.w }.max() ?? 400) + 24, maxY = (delegate.boxes.map { $0.y + $0.h }.max() ?? 240) + 24
        func dimension(_ distance: Double, minimum: Double) -> String {
            let px = max(minimum, ceil(distance))
            return Int(exactly: px).map(String.init) ?? String(px)
        }
        let vw = dimension(maxX - minX, minimum: 200), vh = dimension(maxY - minY, minimum: 120)

        var boxById: [String: ParsedBox] = [:]
        var ambiguousIds = Set<String>()
        for box in delegate.boxes where !box.id.isEmpty {
            if boxById.updateValue(box, forKey: box.id) != nil { ambiguousIds.insert(box.id) }
        }
        for id in ambiguousIds { boxById.removeValue(forKey: id) }

        let connectorStroke = isDark ? "#94A3B8" : "#475569"
        var svgParts = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(vw)\" height=\"\(vh)\" viewBox=\"\(Int(floor(minX))) \(Int(floor(minY))) \(vw) \(vh)\">",
            "<defs><marker id=\"aexusArr\" viewBox=\"0 0 10 10\" refX=\"8\" refY=\"5\" markerWidth=\"6\" markerHeight=\"6\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"\(connectorStroke)\"/></marker></defs>",
            "<rect x=\"\(Int(floor(minX)))\" y=\"\(Int(floor(minY)))\" width=\"\(vw)\" height=\"\(vh)\" fill=\"\(isDark ? "#1E1E22" : "#FFFFFF")\"/>"
        ]
        if delegate.omittedInvalidGeometry { svgParts.append("<!-- Unrepresentable shape geometry omitted. -->") }
        if boxById.count != delegate.boxes.count { svgParts.append("<!-- Missing or duplicate cell IDs: ambiguous connectors omitted. -->") }

        for edge in delegate.edges {
            guard let s = boxById[edge.src], let t = boxById[edge.dst] else { continue }
            let sx = s.x + s.w, sy = s.y + s.h * 0.5, tx = t.x, ty = t.y + t.h * 0.5, mx = (sx + tx) * 0.5
            svgParts.append("<path d=\"M \(Int(sx)) \(Int(sy)) C \(Int(mx)) \(Int(sy)), \(Int(mx)) \(Int(ty)), \(Int(tx)) \(Int(ty))\" fill=\"none\" stroke=\"\(connectorStroke)\" stroke-width=\"2\" marker-end=\"url(#aexusArr)\"/>")
        }

        for b in delegate.boxes {
            let safeTitle = DrawioLabelSanitizer.escapeHTMLText(String(b.title.prefix(28)))
            let colors = isDark ? harmonizeDarkPreviewColors(fill: b.fill, stroke: b.stroke, fontColor: b.fontColor) : (fill: b.fill, stroke: b.stroke, fontColor: b.fontColor)
            svgParts.append("<rect x=\"\(Int(b.x))\" y=\"\(Int(b.y))\" width=\"\(Int(b.w))\" height=\"\(Int(b.h))\" rx=\"10\" fill=\"\(DrawioLabelSanitizer.escapeXMLAttribute(colors.fill))\" stroke=\"\(DrawioLabelSanitizer.escapeXMLAttribute(colors.stroke))\" stroke-width=\"2\"/>")
            if !safeTitle.isEmpty {
                svgParts.append("<text x=\"\(Int((b.x + b.w * 0.5).rounded()))\" y=\"\(Int((b.y + b.h * 0.5 + 4).rounded()))\" text-anchor=\"middle\" fill=\"\(DrawioLabelSanitizer.escapeXMLAttribute(colors.fontColor))\" font-family=\"-apple-system, BlinkMacSystemFont, PingFang SC, sans-serif\" font-size=\"13\" font-weight=\"600\">\(safeTitle)</text>")
            }
        }
        svgParts.append("</svg>")
        return svgParts.joined()
    }

    private static func parseRGBHex(_ raw: String) -> (r: Double, g: Double, b: Double)? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.hasPrefix("#") else { return nil }
        hex.removeFirst()
        if hex.count == 3 { let c = Array(hex); hex = String([c[0], c[0], c[1], c[1], c[2], c[2]]) }
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255.0, Double((v >> 8) & 0xFF) / 255.0, Double(v & 0xFF) / 255.0)
    }

    private static func formatRGBHex(_ r: Double, _ g: Double, _ b: Double) -> String {
        func ch(_ v: Double) -> Int { max(0, min(255, Int((v * 255.0).rounded()))) }
        return String(format: "#%02X%02X%02X", ch(r), ch(g), ch(b))
    }

    private static func perceivedLuminance(_ rgb: (r: Double, g: Double, b: Double)) -> Double {
        0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b
    }

    private static func harmonizeDarkPreviewColors(fill: String, stroke: String, fontColor: String) -> (fill: String, stroke: String, fontColor: String) {
        let resolvedStroke: String
        if stroke == "none" {
            resolvedStroke = "none"
        } else if let s = parseRGBHex(stroke) {
            let lum = perceivedLuminance(s)
            resolvedStroke = lum < 0.18 ? "#94A3B8"
                : lum < 0.55 ? formatRGBHex(s.r + (1 - s.r) * 0.34, s.g + (1 - s.g) * 0.34, s.b + (1 - s.b) * 0.34) : stroke
        } else {
            resolvedStroke = "#60A5FA"
        }

        var fillIsDark = true
        let resolvedFill: String
        if fill == "none" {
            resolvedFill = "none"
        } else if let f = parseRGBHex(fill) {
            let lum = perceivedLuminance(f)
            if lum > 0.58 {
                let base = (r: 0.157, g: 0.165, b: 0.196)
                resolvedFill = parseRGBHex(resolvedStroke != "none" ? resolvedStroke : stroke).map {
                    formatRGBHex(base.r * 0.82 + $0.r * 0.18, base.g * 0.82 + $0.g * 0.18, base.b * 0.82 + $0.b * 0.18)
                } ?? "#282A32"
            } else {
                resolvedFill = fill; fillIsDark = lum < 0.50
            }
        } else {
            resolvedFill = "#282A32"
        }

        let resolvedFont = parseRGBHex(fontColor).map { (fillIsDark && perceivedLuminance($0) < 0.62) ? "#F1F5F9" : fontColor } ?? "#F1F5F9"
        return (resolvedFill, resolvedStroke, resolvedFont)
    }
}
