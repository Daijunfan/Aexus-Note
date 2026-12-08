import Foundation
import AexusCore
import AexusGraph

enum CanvasCommands {
    static let rootHelp = [
        "USAGE:\n  aexus canvas <action> [options]\n\nUNIFIED CANVAS ACTIONS (MindMap + Aexus Pad + AexusCanvasDSL):",
        "  list [--kind all|mindmap|diagram]\n  get <id> [--format dsl|json|xml|svg]",
        "  create [--kind mindmap|diagram] [--title <t>] [--dsl <path|->] [--template <name>] [--var k=v ...]",
        "  update <id> [--title <t>] [--dsl <path|->] [--xml <path|->] [--structure <layout>] [--pin|--favorite]",
        "  duplicate <id>\n  delete <id>\n  convert <id|path|-> --to <mindmap|diagram> [--save] [--title <t>]",
        "  export <id> [--format dsl|drawio|json|svg|md|xmind|opml] [--out <path>]\n  import <path|-> [--kind mindmap|diagram] [--title <t>]",
        "  bindings <canvas-id>\n  backlinks <note-id>\n  bind <canvas-id> <note-id> (--topic <id> | --page <id> --cell <id>)",
        "  unbind <canvas-id> (--topic <id> | --page <id> --cell <id>)",
        "  create-linked-note <canvas-id> (--topic <id> | --page <id> --cell <id>) [--title <t>] [--body <md>]",
        "  compile-to-note <mindmap-id>\n  render <id|path|-> [--dark] [--out <path>]\n  diff <lhsIdOrPath> <rhsIdOrPath>",
        "  validate <path|->\n  template [list | <name> [--var k=v ...] [--create] [--title <t>]]\n  dsl {parse|format|diff|validate|template|compile|svg}"
    ].joined(separator: "\n")

    struct UnifiedCanvasSummary: Encodable { let id: String, kind: String, title: String, nodeCount: Int, edgeCount: Int, updatedAt: Date }
    private struct CanvasBinding: Encodable {
        let canvasId: UUID, canvasTitle: String, kind: String, itemTitle: String, noteId: UUID
        var topicId: UUID? = nil, pageId: String? = nil, cellId: String? = nil
    }

    private static func summary(for mm: MindMapDocument) -> UnifiedCanvasSummary {
        .init(id: mm.id.uuidString, kind: "mindmap", title: mm.title, nodeCount: mm.nodeCount, edgeCount: mm.annotations.relationships.count, updatedAt: mm.updatedAt)
    }
    private static func summary(for d: DrawioDiagram, nodeCount: Int? = nil, edgeCount: Int? = nil) -> UnifiedCanvasSummary {
        .init(id: d.id.uuidString, kind: "diagram", title: d.title, nodeCount: nodeCount ?? d.nodeCount, edgeCount: edgeCount ?? d.edgeCount, updatedAt: d.updatedAt)
    }
    private static func emitSummary(_ s: UnifiedCanvasSummary, prefix: String = "", ctx: CLIContext) {
        ctx.emitSuccess(s) { "\(prefix)[\(s.kind)] \(s.id)\t\(s.title)" }
    }
    private static func requirePos(_ positionals: [String], usage: String) throws -> String {
        guard let v = positionals.first else { throw CLIError.usage("Usage: \(usage)") }; return v
    }

    static func run(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(rootHelp); return }
            throw CLIError.usage("Missing canvas action. Run 'aexus canvas --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(rootHelp); return }

        switch action {
        case "list":
            let kindFilter = (try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind"]).values["kind"] ?? "all").lowercased()
            var items: [UnifiedCanvasSummary] = []
            if kindFilter == "all" || kindFilter == "mindmap" { items += try ctx.mindMapRepository().fetchAllDocuments().map(summary(for:)) }
            if ["all", "diagram", "drawio"].contains(kindFilter) {
                items += try ctx.drawioRepository().fetchAllDiagrams().map { d in
                    let dsl = AexusCanvasDSL.fromDrawioXML(d.xmlContent)
                    return summary(for: d, nodeCount: max(d.nodeCount, dsl.nodes.count), edgeCount: max(d.edgeCount, dsl.edges.count))
                }
            }
            items.sort { $0.updatedAt > $1.updatedAt }
            ctx.emitSuccess(items) { items.isEmpty ? "No canvases." : items.map { "[\($0.kind)] \($0.id)\t\($0.title)\t(nodes:\($0.nodeCount), edges:\($0.edgeCount))" }.joined(separator: "\n") }
        case "get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format"])
            let id = try CLIContext.parseUUID(requirePos(parsed.positionals, usage: "aexus canvas get <id> [--format dsl|json|xml|svg]"), label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx)
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "dsl").lowercased()
            try emitCanvasRepresentation(doc: loaded.dsl, rawXML: loaded.rawXML, rawMindMap: loaded.mindMap, id: id, format: fmt, ctx: ctx)
        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind", "title", "dsl", "template", "folder"], multiValueOptions: ["var"], boolFlags: ["pin", "favorite"])
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            var dslDoc: CanvasDSLDocument
            if let tpl = parsed.values["template"] {
                dslDoc = try unwrapDSLResult(AexusCanvasDSL.applyTemplate(tpl, variables: parseKeyValues(parsed.multiValues["var"] ?? [])))
            } else if let dslPath = parsed.values["dsl"] {
                dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: dslPath)))
            } else {
                let rawKind = (parsed.values["kind"] ?? "mindmap").lowercased()
                guard let kind = parseKind(rawKind) else { throw CLIError.usage("Invalid --kind '\(rawKind)'. Expected mindmap or diagram.") }
                let title = parsed.values["title"] ?? (parsed.positionals.first ?? "Untitled Canvas")
                dslDoc = kind == .mindmap ? CanvasDSLDocument(kind: .mindmap, title: title, nodes: [CanvasDSLNode(id: "root", title: title)]) : CanvasDSLDocument(kind: .diagram, title: title)
            }
            if let ek = parsed.values["kind"] {
                guard let tk = parseKind(ek) else { throw CLIError.usage("Invalid --kind '\(ek)'.") }
                dslDoc = AexusCanvasDSL.convert(dslDoc, to: tk)
            }
            if let t = parsed.values["title"], !t.isEmpty { dslDoc.title = t }
            emitSummary(try saveNewCanvas(dslDoc, folderId: folderId, pinned: parsed.flags.contains("pin") || parsed.flags.contains("favorite"), ctx: ctx), ctx: ctx)
        case "update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "dsl", "xml", "structure"], boolFlags: ["pin", "favorite"])
            let id = try CLIContext.parseUUID(requirePos(parsed.positionals, usage: "aexus canvas update <id> [--title <t>] [--dsl <path|->] [--xml <path|->] [--pin]"), label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx), pinFlag = parsed.flags.contains("pin") || parsed.flags.contains("favorite")
            let structure = try parsed.values["structure"].map { v -> MindMapStructure in
                guard loaded.mindMap != nil else { throw CLIError.usage("--structure is available for mind maps.") }
                guard let m = MindMapStructure.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(v) == .orderedSame }) else {
                    throw CLIError.usage("Unknown mind map structure '\(v)'. Choose \(MindMapStructure.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return m
            }
            if var mm = loaded.mindMap {
                if let dslPath = parsed.values["dsl"] {
                    var dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: dslPath)))
                    if let t = parsed.values["title"] { dslDoc.title = t } else if dslDoc.title == "Untitled Canvas" { dslDoc.title = mm.title }
                    var u = AexusCanvasDSL.toMindMapDocument(dslDoc, existingId: mm.id)
                    u.folderId = mm.folderId; u.isFavorite = mm.isFavorite || pinFlag; u.createdAt = mm.createdAt
                    if let structure { u.structureRaw = structure.rawValue }
                    mm = try ctx.mindMapRepository().saveDocument(u)
                } else {
                    if let t = parsed.values["title"] { mm.title = t }
                    if let structure { mm.structureRaw = structure.rawValue }
                    if pinFlag { mm.isFavorite.toggle() }
                    mm = try ctx.mindMapRepository().saveDocument(mm)
                }
                ctx.notifyMutation(entity: "mindmap"); emitSummary(summary(for: mm), ctx: ctx)
            } else if var d = loaded.diagram {
                let prevXML = d.xmlContent
                if let dslPath = parsed.values["dsl"] {
                    var dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: dslPath)))
                    if let t = parsed.values["title"] { dslDoc.title = t } else if dslDoc.title == "Untitled Canvas" { dslDoc.title = d.title }
                    let diagramDoc = dslDoc.kind == .diagram ? dslDoc : AexusCanvasDSL.convert(dslDoc, to: .diagram)
                    d.title = diagramDoc.title; d.xmlContent = try AexusCanvasDSL.applyingDrawioDSL(diagramDoc, to: d.xmlContent)
                    if d.xmlContent != prevXML { d.svgPreview = AexusCanvasDSL.renderSVG(try AexusCanvasDSL.parseDrawioXML(d.xmlContent)) }
                } else if let xmlPath = parsed.values["xml"] {
                    let xml = try CLIContext.readTextInput(filePath: xmlPath), dslDoc = try parseDrawioXMLStrict(xml)
                    d.xmlContent = xml; d.svgPreview = AexusCanvasDSL.renderSVG(dslDoc)
                    d.nodeCount = flattenedNodeCount(dslDoc.nodes); d.edgeCount = dslDoc.edges.count; d.pageCount = max(1, dslDoc.pages.count)
                    if let t = parsed.values["title"] { d.title = t }
                } else {
                    if let t = parsed.values["title"] { d.title = t }
                    if pinFlag { d.isPinned.toggle() }
                }
                d = try ctx.drawioRepository().saveDiagram(d, indexBindings: d.xmlContent != prevXML || parsed.values["xml"] != nil)
                ctx.notifyMutation(entity: "drawio"); emitSummary(summary(for: d), ctx: ctx)
            }
        case "duplicate":
            let id = try CLIContext.parseUUID(requirePos(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, usage: "aexus canvas duplicate <id>"), label: "canvas")
            if let copy = try ctx.mindMapRepository().duplicateDocument(id: id) {
                ctx.notifyMutation(entity: "mindmap"); emitSummary(summary(for: copy), ctx: ctx)
            } else {
                let repo = try ctx.drawioRepository()
                guard try repo.fetchDiagram(id: id) != nil else { throw CLIError.notFound("Canvas not found: \(id.uuidString)") }
                let copy = try repo.duplicateDiagram(id: id)
                ctx.notifyMutation(entity: "drawio"); emitSummary(summary(for: copy), ctx: ctx)
            }
        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            let id = try CLIContext.parseUUID(requirePos(parsed.positionals, usage: "aexus canvas delete <id> [--yes]"), label: "canvas")
            let mmRepo = try ctx.mindMapRepository(), dRepo = try ctx.drawioRepository(), clRepo = try ctx.crossLinkRepository()
            if try mmRepo.fetchDocument(id: id) != nil {
                try mmRepo.deleteDocument(id: id)
                for l in try clRepo.links(for: .mindMap, id: id) { try clRepo.deleteLink(id: l.id) }
                ctx.notifyMutation(entity: "mindmap"); ctx.emitSuccess(["deletedId": id.uuidString, "kind": "mindmap"]) { "Deleted mindmap \(id.uuidString)." }
            } else if try dRepo.fetchDiagram(id: id) != nil {
                try dRepo.deleteDiagram(id: id)
                for l in try clRepo.links(for: .drawioDiagram, id: id) { try clRepo.deleteLink(id: l.id) }
                ctx.notifyMutation(entity: "drawio"); ctx.emitSuccess(["deletedId": id.uuidString, "kind": "diagram"]) { "Deleted diagram \(id.uuidString)." }
            } else { throw CLIError.notFound("Canvas not found: \(id.uuidString)") }
        case "bindings", "backlinks":
            let raw = try requirePos(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, usage: "aexus canvas \(action) <\(action == "bindings" ? "canvas" : "note")-id>")
            let bindings = try noteBindings(id: try CLIContext.parseUUID(raw, label: "id"), backlinks: action == "backlinks", ctx: ctx)
            ctx.emitSuccess(bindings) {
                bindings.map { ["\($0.kind) \($0.canvasId)", $0.topicId?.uuidString ?? "\($0.pageId ?? "") / \($0.cellId ?? "")", $0.itemTitle, $0.noteId.uuidString].joined(separator: "\t") }.joined(separator: "\n")
            }
        case "bind", "unbind":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["topic", "page", "cell"]), isBinding = action == "bind"
            guard parsed.positionals.count == (isBinding ? 2 : 1) else {
                throw CLIError.usage("Usage: aexus canvas \(action) <canvas-id>\(isBinding ? " <note-id>" : "") (--topic <id> | --page <id> --cell <id>)")
            }
            let id = try CLIContext.parseUUID(parsed.positionals[0], label: "canvas")
            let noteId: UUID?
            if isBinding {
                let existingId = try CLIContext.parseUUID(parsed.positionals[1], label: "note")
                guard let note = try ctx.noteRepository().fetchNote(id: existingId), !note.isDeleted else { throw CLIError.notFound("Note not found: \(existingId.uuidString)") }
                noteId = existingId
            } else { noteId = nil }
            let maps = try ctx.mindMapRepository()
            if var map = try maps.fetchDocument(id: id) {
                guard let raw = parsed.values["topic"] else { throw CLIError.usage("Expected --topic <id>") }
                let topicId = try CLIContext.parseUUID(raw, label: "topic")
                guard let index = map.indexOfNode(id: topicId) else { throw CLIError.notFound("Topic not found: \(topicId)") }
                map.nodes[index].linkedNoteId = noteId; _ = try maps.saveDocument(map); ctx.notifyMutation(entity: "mindmap")
            } else {
                guard let page = parsed.values["page"], let cell = parsed.values["cell"] else { throw CLIError.usage("Expected --page <id> --cell <id>") }
                try ctx.drawioRepository().setNoteBinding(diagramId: id, pageId: page, cellId: cell, noteId: noteId); ctx.notifyMutation(entity: "drawio")
            }
            ctx.emitSuccess(["canvasId": id.uuidString, "action": action]) { isBinding ? "Linked note" : "Unlinked note" }
        case "create-linked-note": try createLinkedNote(args: rest, ctx: ctx)
        case "compile-to-note":
            let id = try CLIContext.parseUUID(requirePos(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, usage: "aexus canvas compile-to-note <mindmap-id>"), label: "mindmap")
            let repo = try ctx.mindMapRepository()
            guard let map = try repo.fetchDocument(id: id) else { throw CLIError.notFound("Mind map not found: \(id.uuidString)") }
            let note = try repo.createCompiledNote(from: map, content: NoteDocument.fromPlainText(renderMarkdownOutline(AexusCanvasDSL.fromMindMapDocument(map))))
            ctx.notifyMutation(entity: "mindmap"); ctx.notifyMutation(entity: "note"); ctx.emitSuccess(note) { "Created note \(note.id.uuidString)\t\(note.title)" }
        case "convert":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["to", "title", "out"], boolFlags: ["save"])
            let src = try requirePos(parsed.positionals, usage: "aexus canvas convert <id|path|-> --to <mindmap|diagram> [--save] [--title <t>] [--out <path>]")
            guard let toRaw = parsed.values["to"], let targetKind = parseKind(toRaw) else { throw CLIError.usage("Missing or invalid --to <mindmap|diagram>.") }
            let sourceDoc = try resolveCanvasFromIdOrPath(src, ctx: ctx)
            var converted = AexusCanvasDSL.convert(sourceDoc, to: targetKind)
            if let title = parsed.values["title"], !title.isEmpty { converted.title = title }
            let formatted = AexusCanvasDSL.format(converted)
            try CLIContext.writeOutputIfNeeded(formatted, outPath: parsed.values["out"])
            if parsed.flags.contains("save") {
                let sourceId = UUID(uuidString: src), source = try sourceId.map { try loadStoredCanvas(id: $0, ctx: ctx) }
                let saved = try saveNewCanvas(converted, folderId: source?.mindMap?.folderId ?? source?.diagram?.folderId, pinned: false, ctx: ctx)
                if let sourceId, sourceDoc.kind != targetKind, let targetId = UUID(uuidString: saved.id) {
                    let fromMap = sourceDoc.kind == .mindmap
                    _ = try ctx.crossLinkRepository().link(sourceKind: .mindMap, sourceId: fromMap ? sourceId : targetId, targetKind: .drawioDiagram, targetId: fromMap ? targetId : sourceId, relation: fromMap ? .compiledTo : .derivedFrom)
                    ctx.notifyMutation(entity: "link")
                }
                emitSummary(saved, prefix: "Saved converted ", ctx: ctx)
            } else { ctx.emitRawOrJSON(raw: formatted, jsonPayload: converted) }
        case "export":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format", "out"])
            let id = try CLIContext.parseUUID(requirePos(parsed.positionals, usage: "aexus canvas export <id> [--format dsl|drawio|json|svg|md|xmind|opml] [--out <path>]"), label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx), ext = parsed.values["out"].map { URL(fileURLWithPath: $0).pathExtension.lowercased() }
            let fmt = (parsed.values["format"] ?? (["xmind", "opml", "drawio"].contains(ext ?? "") ? ext : nil) ?? ctx.parsed.format?.rawValue ?? "dsl").lowercased()
            if fmt == "xmind" { throw CLIError.usage("Legacy binary mind map export has been retired. Use --format dsl, drawio, json, svg, or md.") }
            let output = try renderExportString(doc: loaded.dsl, rawXML: loaded.rawXML, rawMindMap: loaded.mindMap, format: fmt)
            try CLIContext.writeOutputIfNeeded(output, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: output, jsonPayload: ["id": id.uuidString, "format": fmt, "content": output])
        case "import":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind", "title", "folder", "id"])
            let pathRaw = try requirePos(parsed.positionals, usage: "aexus canvas import <path|-> [--id <uuid>] [--kind mindmap|diagram] [--title <t>] [--folder <id>]")
            let existingId = try parsed.values["id"].map { try CLIContext.parseUUID($0, label: "canvas") }, folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let fileExt = pathRaw == "-" ? "" : DatabaseManager.resolveEnvironmentPath(pathRaw, isDirectory: false).pathExtension.lowercased()
            if ["xmind", "opml"].contains(fileExt) { throw CLIError.usage("Legacy .\(fileExt) import has been retired. Import .drawio, .dsl, or JSON instead.") }
            let rawText = try CLIContext.readTextInput(filePath: pathRaw), trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            var doc: CanvasDSLDocument, rawDrawio: String?
            if trimmed.hasPrefix("<mxfile") || trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<mxGraphModel") || pathRaw.lowercased().hasSuffix(".drawio") || pathRaw.lowercased().hasSuffix(".xml") {
                doc = try parseDrawioXMLStrict(rawText); rawDrawio = rawText
            } else if trimmed.hasPrefix("{") { doc = try AexusCanvasDSL.parseMindMapJSON(Data(rawText.utf8)) }
            else { doc = try unwrapDSLResult(AexusCanvasDSL.parse(rawText)) }
            if let kRaw = parsed.values["kind"] {
                guard let k = parseKind(kRaw) else { throw CLIError.usage("Invalid --kind '\(kRaw)'.") }
                doc = AexusCanvasDSL.convert(doc, to: k)
            }
            if let t = parsed.values["title"], !t.isEmpty { doc.title = t }
            let saved = existingId != nil ? try updateExistingCanvas(id: existingId!, doc: doc, folderId: folderId, ctx: ctx, originalXML: rawDrawio)
                : try saveNewCanvas(doc, folderId: folderId, pinned: false, ctx: ctx, originalXML: rawDrawio)
            emitSummary(saved, prefix: "Imported ", ctx: ctx)
        case "render":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out"], boolFlags: ["dark"])
            let doc = try resolveCanvasFromIdOrPath(requirePos(parsed.positionals, usage: "aexus canvas render <id|path|-> [--dark] [--out <path>]"), ctx: ctx)
            let svg = AexusCanvasDSL.renderSVG(doc, isDark: parsed.flags.contains("dark"))
            try CLIContext.writeOutputIfNeeded(svg, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: svg, jsonPayload: ["title": doc.title, "kind": doc.kind.rawValue, "svg": svg])
        case "diff":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard parsed.positionals.count >= 2 else { throw CLIError.usage("Usage: aexus canvas diff <lhsIdOrPath> <rhsIdOrPath>") }
            let diff = AexusCanvasDSL.diff(try resolveCanvasFromIdOrPath(parsed.positionals[0], ctx: ctx), try resolveCanvasFromIdOrPath(parsed.positionals[1], ctx: ctx))
            ctx.emitSuccess(diff) { diff.summaryText() }
        case "validate":
            let target = try requirePos(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, usage: "aexus canvas validate <path|->")
            let doc = try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: target))), formatted = AexusCanvasDSL.format(doc)
            ctx.emitSuccess(["valid": AnyEncodable(true), "kind": AnyEncodable(doc.kind.rawValue), "title": AnyEncodable(doc.title), "nodes": AnyEncodable(doc.nodes.count), "edges": AnyEncodable(doc.edges.count)]) {
                "Valid \(doc.kind.rawValue) DSL: \"\(doc.title)\" (\(formatted.split(separator: "\n").count) lines)"
            }
        case "template": try runTemplate(args: rest, ctx: ctx)
        case "dsl": try runDSLSubcommand(args: rest, ctx: ctx)
        default: throw CLIError.usage("Unknown canvas action '\(action)'. Run 'aexus canvas --help'.")
        }
    }

    private static func runTemplate(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["title", "out"], multiValueOptions: ["var"], boolFlags: ["list", "create"])
        if parsed.flags.contains("list") || parsed.positionals.isEmpty || parsed.positionals.first == "list" {
            let list = AexusCanvasDSL.availableTemplates().map { ["name": $0.rawValue, "kind": $0.kind.rawValue, "description": $0.description] }
            ctx.emitSuccess(list) { AexusCanvasDSL.availableTemplates().map { "\($0.rawValue)\t[\($0.kind.rawValue)]\t\($0.description)" }.joined(separator: "\n") }; return
        }
        let name = parsed.positionals[0]
        guard AexusCanvasDSL.availableTemplates().contains(where: { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame }) else { throw CLIError.notFound("Unknown canvas template '\(name)'.") }
        var doc = try unwrapDSLResult(AexusCanvasDSL.applyTemplate(name, variables: parseKeyValues(parsed.multiValues["var"] ?? [])))
        if let title = parsed.values["title"], !title.isEmpty { doc.title = title }
        let dslText = AexusCanvasDSL.format(doc)
        try CLIContext.writeOutputIfNeeded(dslText, outPath: parsed.values["out"])
        if parsed.flags.contains("create") { emitSummary(try saveNewCanvas(doc, folderId: nil, pinned: false, ctx: ctx), prefix: "Created ", ctx: ctx) }
        else { ctx.emitRawOrJSON(raw: dslText, jsonPayload: ["template": AnyEncodable(name), "dsl": AnyEncodable(dslText), "document": AnyEncodable(doc)]) }
    }

    private static func runDSLSubcommand(args: [String], ctx: CLIContext) throws {
        guard let sub = args.first?.lowercased() else { throw CLIError.usage("Usage: aexus canvas dsl {parse|format|diff|validate|template|compile|svg}") }
        let rest = Array(args.dropFirst())
        switch sub {
        case "templates": try runTemplate(args: ["list"] + rest, ctx: ctx)
        case "template": try runTemplate(args: rest, ctx: ctx)
        case "validate", "parse":
            let target = try requirePos(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, usage: "aexus canvas dsl \(sub) <path|->")
            let doc = try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: target)))
            ctx.emitSuccess(doc) { "Parsed \(doc.kind.rawValue) '\(doc.title)': \(doc.nodes.count) top-level nodes, \(doc.groups.count) groups, \(doc.edges.count) edges" }
        case "format":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out"])
            let target = try requirePos(parsed.positionals, usage: "aexus canvas dsl format <path|-> [--out <path>]")
            let formatted = AexusCanvasDSL.format(try unwrapDSLResult(AexusCanvasDSL.parse(try CLIContext.readTextInput(filePath: target))))
            try CLIContext.writeOutputIfNeeded(formatted, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: formatted, jsonPayload: ["dsl": formatted])
        case "diff": try run(args: ["diff"] + rest, ctx: ctx)
        case "svg": try run(args: ["render"] + rest, ctx: ctx)
        case "compile":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["to", "out"])
            let target = try requirePos(parsed.positionals, usage: "aexus canvas dsl compile <path|-> --to <drawio|mindmap|svg|dsl> [--out <path>]")
            let to = (parsed.values["to"] ?? "drawio").lowercased(), doc = try resolveCanvasFromIdOrPath(target, ctx: ctx)
            let out: String
            switch to {
            case "drawio", "xml": out = AexusCanvasDSL.toDrawioXML(doc)
            case "mindmap", "json": out = String(data: AexusCanvasDSL.toMindMapJSON(doc), encoding: .utf8) ?? "{}"
            case "svg": out = AexusCanvasDSL.renderSVG(doc)
            case "dsl": out = AexusCanvasDSL.format(doc)
            default: throw CLIError.usage("Unsupported compile target '\(to)'. Expected: drawio, mindmap, svg, dsl.")
            }
            try CLIContext.writeOutputIfNeeded(out, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: out, jsonPayload: ["to": to, "output": out])
        default: throw CLIError.usage("Unknown canvas dsl subcommand '\(sub)'.")
        }
    }

    private static func flattenedNodeCount(_ nodes: [CanvasDSLNode]) -> Int { nodes.reduce(0) { $0 + 1 + flattenedNodeCount($1.children) } }
    private static func parseKind(_ raw: String) -> CanvasDSLKind? {
        ["mindmap": .mindmap, "mind_map": .mindmap, "xmind": .mindmap, "diagram": .diagram, "drawio": .diagram, "flowchart": .diagram][raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }
    private static func parseKeyValues(_ rawItems: [String]) -> [String: String] {
        var dict: [String: String] = [:]
        for item in rawItems { if let eq = item.firstIndex(of: "=") { let k = String(item[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines); if !k.isEmpty { dict[k] = String(item[item.index(after: eq)...]) } } }
        return dict
    }
    private static func parseDrawioXMLStrict(_ xml: String) throws -> CanvasDSLDocument {
        let parsedXML: XMLDocument
        do { parsedXML = try XMLDocument(xmlString: xml, options: []) } catch { throw CLIError.usage("Invalid or corrupt Aexus Pad XML: \(error.localizedDescription)") }
        let rootName = parsedXML.rootElement()?.name?.lowercased() ?? ""
        guard rootName == "mxfile" || rootName == "mxgraphmodel" else { throw CLIError.usage("Invalid Aexus Pad XML root element '<\(rootName)>': expected <mxfile> or <mxGraphModel>.") }
        do { return try AexusCanvasDSL.parseDrawioXML(xml) } catch { throw CLIError.usage("Invalid or corrupt Aexus Pad XML: \(error.localizedDescription)") }
    }
    private static func unwrapDSLResult<T>(_ result: Result<T, [CanvasDSLDiagnostic]>) throws -> T {
        switch result {
        case .success(let value): return value
        case .failure(let diags): throw CLIError.usage(diags.map { $0.errorDescription ?? $0.message }.joined(separator: "\n"), code: "dsl_validation_error", details: AnyEncodable(diags))
        }
    }
    private static func loadStoredCanvas(id: UUID, ctx: CLIContext) throws -> (dsl: CanvasDSLDocument, rawXML: String?, mindMap: MindMapDocument?, diagram: DrawioDiagram?) {
        if let mm = try ctx.mindMapRepository().fetchDocument(id: id) { return (AexusCanvasDSL.fromMindMapDocument(mm), nil, mm, nil) }
        let dRepo = try ctx.drawioRepository()
        if let d = try dRepo.fetchDiagram(id: id) {
            var dsl = try AexusCanvasDSL.parseDrawioXML(d.xmlContent, noteBindings: dRepo.fetchBindings(forDiagram: id)); dsl.title = d.title; return (dsl, d.xmlContent, nil, d)
        }
        throw CLIError.notFound("Canvas not found: \(id.uuidString)")
    }
    private static func resolveCanvasFromIdOrPath(_ idOrPath: String, ctx: CLIContext) throws -> CanvasDSLDocument {
        if idOrPath != "-", let uuid = UUID(uuidString: idOrPath) { return try loadStoredCanvas(id: uuid, ctx: ctx).dsl }
        let rawText = try CLIContext.readTextInput(filePath: idOrPath), trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<mxfile") || trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<mxGraphModel") {
            do { return try AexusCanvasDSL.parseDrawioXML(rawText) } catch { throw CLIError.usage("Invalid or corrupt Aexus Pad XML: \(error.localizedDescription)") }
        }
        return trimmed.hasPrefix("{") ? try AexusCanvasDSL.parseMindMapJSON(Data(rawText.utf8)) : try unwrapDSLResult(AexusCanvasDSL.parse(rawText))
    }
    private static func saveNewCanvas(_ doc: CanvasDSLDocument, folderId: UUID?, pinned: Bool, ctx: CLIContext, originalXML: String? = nil) throws -> UnifiedCanvasSummary {
        if doc.kind == .mindmap {
            var model = AexusCanvasDSL.toMindMapDocument(doc); model.folderId = folderId; model.isFavorite = pinned
            let saved = try ctx.mindMapRepository().saveDocument(model, preserveUpdatedAt: true); ctx.notifyMutation(entity: "mindmap"); return summary(for: saved)
        }
        let created = try ctx.drawioRepository().createDiagram(title: doc.title, folderId: folderId, xmlContent: originalXML ?? AexusCanvasDSL.toDrawioXML(doc), svgPreview: AexusCanvasDSL.renderSVG(doc), isPinned: pinned, autoBindNewNodes: false, indexBindings: true)
        ctx.notifyMutation(entity: "drawio"); return summary(for: created)
    }
    private static func updateExistingCanvas(id: UUID, doc: CanvasDSLDocument, folderId: UUID?, ctx: CLIContext, originalXML: String? = nil) throws -> UnifiedCanvasSummary {
        let mmRepo = try ctx.mindMapRepository()
        if let existingMM = try mmRepo.fetchDocument(id: id) {
            var u = AexusCanvasDSL.toMindMapDocument(doc.kind == .mindmap ? doc : AexusCanvasDSL.convert(doc, to: .mindmap))
            u.id = existingMM.id; u.folderId = folderId ?? existingMM.folderId; u.isFavorite = existingMM.isFavorite; u.createdAt = existingMM.createdAt
            let saved = try mmRepo.saveDocument(u, preserveUpdatedAt: false); ctx.notifyMutation(entity: "mindmap"); return summary(for: saved)
        }
        let dRepo = try ctx.drawioRepository()
        if var existing = try dRepo.fetchDiagram(id: id) {
            let normalized = doc.kind == .diagram ? doc : AexusCanvasDSL.convert(doc, to: .diagram), prevXML = existing.xmlContent
            existing.title = normalized.title; if let folderId { existing.folderId = folderId }
            existing.xmlContent = try originalXML ?? AexusCanvasDSL.applyingDrawioDSL(normalized, to: prevXML)
            let indexBindings = originalXML != nil || existing.xmlContent != prevXML
            if indexBindings { existing.svgPreview = AexusCanvasDSL.renderSVG(try AexusCanvasDSL.parseDrawioXML(existing.xmlContent)) }
            let saved = try dRepo.saveDiagram(existing, indexBindings: indexBindings); ctx.notifyMutation(entity: "drawio"); return summary(for: saved)
        }
        throw CLIError.notFound("Canvas not found: \(id.uuidString)")
    }
    private static func createLinkedNote(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["topic", "page", "cell", "title", "body"])
        let id = try CLIContext.parseUUID(requirePos(parsed.positionals, usage: "aexus canvas create-linked-note <canvas-id> (--topic <id> | --page <id> --cell <id>) [--title <t>] [--body <md>]"), label: "canvas")
        let maps = try ctx.mindMapRepository(), diagrams = try ctx.drawioRepository(), notes = try ctx.noteRepository()
        let existingNoteId: UUID?, folderId: UUID?, defaultTitle: String, defaultBody: String, kind: String, bind: (UUID) throws -> Void
        if var map = try maps.fetchDocument(id: id) {
            guard let raw = parsed.values["topic"] else { throw CLIError.usage("Expected --topic <id>") }
            let topicId = try CLIContext.parseUUID(raw, label: "topic")
            guard let index = map.indexOfNode(id: topicId) else { throw CLIError.notFound("Topic not found: \(topicId)") }
            existingNoteId = map.nodes[index].linkedNoteId; folderId = map.folderId; defaultTitle = map.nodes[index].displayTitle; defaultBody = map.nodes[index].noteText; kind = "mindmap"
            bind = { map.nodes[index].linkedNoteId = $0; _ = try maps.saveDocument(map) }
        } else {
            guard let page = parsed.values["page"], let cell = parsed.values["cell"] else { throw CLIError.usage("Expected --page <id> --cell <id>") }
            guard let diagram = try diagrams.fetchDiagram(id: id), let label = try diagrams.shapeLabel(diagramId: id, pageId: page, cellId: cell) else {
                throw CLIError.notFound("Aexus Pad shape not found: \(page) / \(cell)")
            }
            existingNoteId = try diagrams.fetchBindings(forDiagram: id).first { $0.pageId == page && $0.cellId == cell }?.noteId
            folderId = diagram.folderId; defaultTitle = label.isEmpty ? "Untitled Note" : label; defaultBody = ""; kind = "diagram"
            bind = { try diagrams.setNoteBinding(diagramId: id, pageId: page, cellId: cell, noteId: $0) }
        }
        if let existingNoteId, let note = try notes.fetchNote(id: existingNoteId), !note.isDeleted {
            ctx.emitSuccess(["noteId": note.id.uuidString, "canvasId": id.uuidString]) { "Linked note \(note.id.uuidString)" }; return
        }
        let title = parsed.values["title"] ?? defaultTitle, body = parsed.values["body"] ?? defaultBody
        let note = try notes.createNote(inFolder: folderId, title: title, document: ImportExportService().parseMarkdown("# \(title)\n\n\(body)"))
        do { try bind(note.id) } catch { try? notes.permanentlyDeleteNote(id: note.id); throw error }
        ctx.notifyMutation(entity: kind == "diagram" ? "drawio" : kind); ctx.notifyMutation(entity: "note")
        ctx.emitSuccess(["noteId": note.id.uuidString, "canvasId": id.uuidString]) { "Created linked note \(note.id.uuidString)" }
    }
    private static func noteBindings(id: UUID, backlinks: Bool, ctx: CLIContext) throws -> [CanvasBinding] {
        let maps = try ctx.mindMapRepository(), diagrams = try ctx.drawioRepository()
        let workbooks = backlinks ? try maps.fetchDocuments(linkedNoteId: id) : try [maps.fetchDocument(id: id)].compactMap { $0 }
        let topics = workbooks.flatMap { map in
            map.nodes.compactMap { t -> CanvasBinding? in
                guard let noteId = t.linkedNoteId, !backlinks || noteId == id else { return nil }
                return CanvasBinding(canvasId: map.id, canvasTitle: map.title, kind: "mindmap", itemTitle: t.displayTitle, noteId: noteId, topicId: t.id)
            }
        }
        if backlinks {
            let compiledMaps = try ctx.crossLinkRepository().links(for: .note, id: id)
                .filter { $0.sourceKind == .mindMap && $0.targetId == id && $0.relationType == CrossLinkRelationType.compiledTo.rawValue }
                .compactMap { l -> CanvasBinding? in (try maps.fetchDocument(id: l.sourceId)).map { CanvasBinding(canvasId: $0.id, canvasTitle: $0.title, kind: "mindmap", itemTitle: $0.title, noteId: id) } }
            return topics + compiledMaps + (try diagrams.fetchDiagramBacklinks(forNote: id)).map {
                CanvasBinding(canvasId: $0.diagramId, canvasTitle: $0.diagramTitle, kind: "diagram", itemTitle: $0.cellLabel, noteId: $0.noteId, pageId: $0.pageId, cellId: $0.cellId)
            }
        }
        if !workbooks.isEmpty { return topics }
        guard let diagram = try diagrams.fetchDiagram(id: id) else { throw CLIError.notFound("Canvas not found: \(id.uuidString)") }
        return try diagrams.fetchBindings(forDiagram: id).map { CanvasBinding(canvasId: id, canvasTitle: diagram.title, kind: "diagram", itemTitle: $0.cellLabel, noteId: $0.noteId, pageId: $0.pageId, cellId: $0.cellId) }
    }
    private static func renderExportString(doc: CanvasDSLDocument, rawXML: String?, rawMindMap: MindMapDocument?, format: String) throws -> String {
        switch format {
        case "dsl": return AexusCanvasDSL.format(doc)
        case "xml", "drawio": return rawXML ?? AexusCanvasDSL.toDrawioXML(doc)
        case "json":
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let rawMindMap { enc.dateEncodingStrategy = .secondsSince1970; return String(data: try enc.encode(rawMindMap), encoding: .utf8) ?? "{}" }
            enc.dateEncodingStrategy = .iso8601; return String(data: try enc.encode(doc), encoding: .utf8) ?? "{}"
        case "svg": return AexusCanvasDSL.renderSVG(doc)
        case "md", "markdown": return renderMarkdownOutline(doc)
        default: throw CLIError.usage("Unsupported text export format '\(format)'. Expected: dsl, drawio, json, svg, md.")
        }
    }
    private static func emitCanvasRepresentation(doc: CanvasDSLDocument, rawXML: String?, rawMindMap: MindMapDocument?, id: UUID, format: String, ctx: CLIContext) throws {
        if ctx.parsed.json { ctx.emitSuccess(doc) { "" }; return }
        ctx.emitRawOrJSON(raw: try renderExportString(doc: doc, rawXML: rawXML, rawMindMap: rawMindMap, format: format), jsonPayload: doc)
    }
    private static func renderMarkdownOutline(_ doc: CanvasDSLDocument) -> String {
        var lines = ["# \(doc.title)", ""]
        if doc.kind == .mindmap {
            func emitNode(_ n: CanvasDSLNode, depth: Int) {
                let indent = String(repeating: "  ", count: depth)
                lines.append("\(indent)- \(n.title)")
                if !n.noteText.isEmpty { lines.append("\(indent)  > \(n.noteText.replacingOccurrences(of: "\n", with: " "))") }
                for child in n.children { emitNode(child, depth: depth + 1) }
            }
            for root in doc.nodes { emitNode(root, depth: 0) }
        } else {
            lines += doc.groups.map { "## Group: \($0.label)" } + doc.nodes.map { "- **\($0.title)** (`\($0.id)`)" }
                + doc.edges.map { "- \($0.sourceId) -> \($0.targetId)\($0.label.isEmpty ? "" : " (\($0.label))")" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
