import Foundation
import AexusCore
import AexusGraph

enum CanvasCommands {
    static let rootHelp = """
    USAGE:
      aexus canvas <action> [options]

    UNIFIED CANVAS ACTIONS (MindMap + Draw.io + AexusCanvasDSL):
      list [--kind all|mindmap|diagram]
      get <id> [--format dsl|json|xml|svg]
      create [--kind mindmap|diagram] [--title <t>] [--dsl <path|->] [--template <name>] [--var k=v ...]
      update <id> [--title <t>] [--dsl <path|->] [--xml <path|->] [--structure <layout>] [--pin|--favorite]
      duplicate <id>
      delete <id>
      convert <id|path|-> --to <mindmap|diagram> [--save] [--title <t>]
      export <id> [--format dsl|drawio|json|svg|md|xmind|opml] [--out <path>]
      import <path|-> [--kind mindmap|diagram] [--title <t>]
      bindings <canvas-id>
      backlinks <note-id>
      bind <canvas-id> <note-id> (--topic <id> | --page <id> --cell <id>)
      unbind <canvas-id> (--topic <id> | --page <id> --cell <id>)
      create-linked-note <canvas-id> (--topic <id> | --page <id> --cell <id>) [--title <t>] [--body <md>]
      compile-to-note <mindmap-id>
      render <id|path|-> [--dark] [--out <path>]
      diff <lhsIdOrPath> <rhsIdOrPath>
      validate <path|->
      template [list | <name> [--var k=v ...] [--create] [--title <t>]]
      dsl {parse|format|diff|validate|template|compile|svg}
    """

    struct UnifiedCanvasSummary: Encodable {
        let id: String
        let kind: String
        let title: String
        let nodeCount: Int
        let edgeCount: Int
        let updatedAt: Date
    }

    private struct CanvasBinding: Encodable {
        let canvasId: UUID
        let canvasTitle: String
        let kind: String
        let itemTitle: String
        let noteId: UUID
        var topicId: UUID? = nil
        var pageId: String? = nil
        var cellId: String? = nil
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
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind"])
            let kindFilter = (parsed.values["kind"] ?? "all").lowercased()
            let mmRepo = try ctx.mindMapRepository()
            let dRepo = try ctx.drawioRepository()

            var items: [UnifiedCanvasSummary] = []
            if kindFilter == "all" || kindFilter == "mindmap" {
                for mm in try mmRepo.fetchAllDocuments() {
                    items.append(UnifiedCanvasSummary(
                        id: mm.id.uuidString,
                        kind: "mindmap",
                        title: mm.title,
                        nodeCount: mm.nodeCount,
                        edgeCount: mm.annotations.relationships.count,
                        updatedAt: mm.updatedAt
                    ))
                }
            }
            if kindFilter == "all" || kindFilter == "diagram" || kindFilter == "drawio" {
                for d in try dRepo.fetchAllDiagrams() {
                    let dsl = AexusCanvasDSL.fromDrawioXML(d.xmlContent)
                    items.append(UnifiedCanvasSummary(
                        id: d.id.uuidString,
                        kind: "diagram",
                        title: d.title,
                        nodeCount: max(d.nodeCount, dsl.nodes.count),
                        edgeCount: max(d.edgeCount, dsl.edges.count),
                        updatedAt: d.updatedAt
                    ))
                }
            }
            items.sort { $0.updatedAt > $1.updatedAt }
            ctx.emitSuccess(items) {
                if items.isEmpty { return "No canvases." }
                return items.map { "[\($0.kind)] \($0.id)\t\($0.title)\t(nodes:\($0.nodeCount), edges:\($0.edgeCount))" }.joined(separator: "\n")
            }

        case "get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas get <id> [--format dsl|json|xml|svg]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx)
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "dsl").lowercased()
            try emitCanvasRepresentation(doc: loaded.dsl, rawXML: loaded.rawXML, rawMindMap: loaded.mindMap, id: id, format: fmt, ctx: ctx)

        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["kind", "title", "dsl", "template", "folder"],
                multiValueOptions: ["var"],
                boolFlags: ["pin", "favorite"]
            )
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            var dslDoc: CanvasDSLDocument
            if let tplName = parsed.values["template"] {
                let vars = parseKeyValues(parsed.multiValues["var"] ?? [])
                dslDoc = try unwrapDSLResult(AexusCanvasDSL.applyTemplate(tplName, variables: vars))
            } else if let dslPath = parsed.values["dsl"] {
                let text = try CLIContext.readTextInput(filePath: dslPath)
                dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(text))
            } else {
                let rawKind = (parsed.values["kind"] ?? "mindmap").lowercased()
                guard let kind = parseKind(rawKind) else {
                    throw CLIError.usage("Invalid --kind '\(rawKind)'. Expected mindmap or diagram.")
                }
                let title = parsed.values["title"] ?? (parsed.positionals.first ?? "Untitled Canvas")
                if kind == .mindmap {
                    dslDoc = CanvasDSLDocument(
                        kind: .mindmap,
                        title: title,
                        nodes: [CanvasDSLNode(id: "root", title: title)]
                    )
                } else {
                    dslDoc = CanvasDSLDocument(kind: .diagram, title: title)
                }
            }

            if let explicitKind = parsed.values["kind"] {
                guard let targetKind = parseKind(explicitKind) else {
                    throw CLIError.usage("Invalid --kind '\(explicitKind)'.")
                }
                dslDoc = AexusCanvasDSL.convert(dslDoc, to: targetKind)
            }
            if let titleOverride = parsed.values["title"], !titleOverride.isEmpty {
                dslDoc.title = titleOverride
            }

            let pinned = parsed.flags.contains("pin") || parsed.flags.contains("favorite")
            let saved = try saveNewCanvas(dslDoc, folderId: folderId, pinned: pinned, ctx: ctx)
            ctx.emitSuccess(saved) { "[\(saved.kind)] \(saved.id)\t\(saved.title)" }

        case "update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "dsl", "xml", "structure"],
                boolFlags: ["pin", "favorite"]
            )
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas update <id> [--title <t>] [--dsl <path|->] [--xml <path|->] [--pin]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx)
            let structure = try parsed.values["structure"].map { value in
                guard loaded.mindMap != nil else { throw CLIError.usage("--structure is available for mind maps.") }
                guard let match = MindMapStructure.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) else {
                    throw CLIError.usage("Unknown mind map structure '\(value)'. Choose \(MindMapStructure.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return match
            }

            if var mm = loaded.mindMap {
                if let dslPath = parsed.values["dsl"] {
                    let text = try CLIContext.readTextInput(filePath: dslPath)
                    var dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(text))
                    if let t = parsed.values["title"] {
                        dslDoc.title = t
                    } else if dslDoc.title == "Untitled Canvas" {
                        dslDoc.title = mm.title
                    }
                    var updated = AexusCanvasDSL.toMindMapDocument(dslDoc, existingId: mm.id)
                    updated.folderId = mm.folderId
                    updated.isFavorite = mm.isFavorite || parsed.flags.contains("pin") || parsed.flags.contains("favorite")
                    updated.createdAt = mm.createdAt
                    if let structure { updated.structureRaw = structure.rawValue }
                    mm = try ctx.mindMapRepository().saveDocument(updated)
                } else {
                    if let t = parsed.values["title"] { mm.title = t }
                    if let structure { mm.structureRaw = structure.rawValue }
                    if parsed.flags.contains("pin") || parsed.flags.contains("favorite") {
                        mm.isFavorite.toggle()
                    }
                    mm = try ctx.mindMapRepository().saveDocument(mm)
                }
                ctx.notifyMutation(entity: "mindmap")
                let summary = UnifiedCanvasSummary(
                    id: mm.id.uuidString,
                    kind: "mindmap",
                    title: mm.title,
                    nodeCount: mm.nodeCount,
                    edgeCount: mm.annotations.relationships.count,
                    updatedAt: mm.updatedAt
                )
                ctx.emitSuccess(summary) { "[mindmap] \(summary.id)\t\(summary.title)" }
            } else if var diagram = loaded.diagram {
                let previousXML = diagram.xmlContent
                if let dslPath = parsed.values["dsl"] {
                    let text = try CLIContext.readTextInput(filePath: dslPath)
                    var dslDoc = try unwrapDSLResult(AexusCanvasDSL.parse(text))
                    if let t = parsed.values["title"] {
                        dslDoc.title = t
                    } else if dslDoc.title == "Untitled Canvas" {
                        dslDoc.title = diagram.title
                    }
                    let diagramDoc = dslDoc.kind == .diagram ? dslDoc : AexusCanvasDSL.convert(dslDoc, to: .diagram)
                    diagram.title = diagramDoc.title
                    diagram.xmlContent = try AexusCanvasDSL.applyingDrawioDSL(diagramDoc, to: diagram.xmlContent)
                    if diagram.xmlContent != previousXML {
                        diagram.svgPreview = AexusCanvasDSL.renderSVG(try AexusCanvasDSL.parseDrawioXML(diagram.xmlContent))
                    }
                } else if let xmlPath = parsed.values["xml"] {
                    let xml = try CLIContext.readTextInput(filePath: xmlPath)
                    let parsedXML: XMLDocument
                    do {
                        parsedXML = try XMLDocument(xmlString: xml, options: [])
                    } catch {
                        throw CLIError.usage("Invalid or corrupt Draw.io XML: \(error.localizedDescription)")
                    }
                    let rootName = parsedXML.rootElement()?.name?.lowercased() ?? ""
                    guard rootName == "mxfile" || rootName == "mxgraphmodel" else {
                        throw CLIError.usage("Invalid Draw.io XML root element '<\(rootName)>': expected <mxfile> or <mxGraphModel>.")
                    }
                    let dslDoc: CanvasDSLDocument
                    do {
                        dslDoc = try AexusCanvasDSL.parseDrawioXML(xml)
                    } catch {
                        throw CLIError.usage("Invalid or corrupt Draw.io XML: \(error.localizedDescription)")
                    }
                    diagram.xmlContent = xml
                    diagram.svgPreview = AexusCanvasDSL.renderSVG(dslDoc)
                    diagram.nodeCount = flattenedNodeCount(dslDoc.nodes)
                    diagram.edgeCount = dslDoc.edges.count
                    diagram.pageCount = max(1, dslDoc.pages.count)
                    if let t = parsed.values["title"] { diagram.title = t }
                } else {
                    if let t = parsed.values["title"] { diagram.title = t }
                    if parsed.flags.contains("pin") || parsed.flags.contains("favorite") {
                        diagram.isPinned.toggle()
                    }
                }
                diagram = try ctx.drawioRepository().saveDiagram(
                    diagram, indexBindings: diagram.xmlContent != previousXML || parsed.values["xml"] != nil
                )
                ctx.notifyMutation(entity: "drawio")
                let summary = UnifiedCanvasSummary(
                    id: diagram.id.uuidString,
                    kind: "diagram",
                    title: diagram.title,
                    nodeCount: diagram.nodeCount,
                    edgeCount: diagram.edgeCount,
                    updatedAt: diagram.updatedAt
                )
                ctx.emitSuccess(summary) { "[diagram] \(summary.id)\t\(summary.title)" }
            }

        case "duplicate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let idRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus canvas duplicate <id>") }
            let id = try CLIContext.parseUUID(idRaw, label: "canvas")
            if let copy = try ctx.mindMapRepository().duplicateDocument(id: id) {
                ctx.notifyMutation(entity: "mindmap")
                let saved = UnifiedCanvasSummary(id: copy.id.uuidString, kind: "mindmap", title: copy.title,
                                                 nodeCount: copy.nodeCount, edgeCount: copy.annotations.relationships.count, updatedAt: copy.updatedAt)
                ctx.emitSuccess(saved) { "[mindmap] \(saved.id)\t\(saved.title)" }
            } else {
                let repo = try ctx.drawioRepository()
                guard try repo.fetchDiagram(id: id) != nil else { throw CLIError.notFound("Canvas not found: \(id.uuidString)") }
                let copy = try repo.duplicateDiagram(id: id)
                ctx.notifyMutation(entity: "drawio")
                let saved = UnifiedCanvasSummary(id: copy.id.uuidString, kind: "diagram", title: copy.title,
                                                 nodeCount: copy.nodeCount, edgeCount: copy.edgeCount, updatedAt: copy.updatedAt)
                ctx.emitSuccess(saved) { "[diagram] \(saved.id)\t\(saved.title)" }
            }

        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas delete <id> [--yes]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "canvas")
            let mmRepo = try ctx.mindMapRepository()
            let dRepo = try ctx.drawioRepository()
            let clRepo = try ctx.crossLinkRepository()
            if try mmRepo.fetchDocument(id: id) != nil {
                try mmRepo.deleteDocument(id: id)
                for link in try clRepo.links(for: .mindMap, id: id) {
                    try clRepo.deleteLink(id: link.id)
                }
                ctx.notifyMutation(entity: "mindmap")
                ctx.emitSuccess(["deletedId": id.uuidString, "kind": "mindmap"]) { "Deleted mindmap \(id.uuidString)." }
            } else if try dRepo.fetchDiagram(id: id) != nil {
                try dRepo.deleteDiagram(id: id)
                for link in try clRepo.links(for: .drawioDiagram, id: id) {
                    try clRepo.deleteLink(id: link.id)
                }
                ctx.notifyMutation(entity: "drawio")
                ctx.emitSuccess(["deletedId": id.uuidString, "kind": "diagram"]) { "Deleted diagram \(id.uuidString)." }
            } else {
                throw CLIError.notFound("Canvas not found: \(id.uuidString)")
            }

        case "bindings", "backlinks":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let raw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas \(action) <\(action == "bindings" ? "canvas" : "note")-id>")
            }
            let id = try CLIContext.parseUUID(raw, label: "id")
            let bindings = try noteBindings(id: id, backlinks: action == "backlinks", ctx: ctx)
            ctx.emitSuccess(bindings) {
                bindings.map {
                    ["\($0.kind) \($0.canvasId)", $0.topicId?.uuidString ?? "\($0.pageId ?? "") / \($0.cellId ?? "")",
                     $0.itemTitle, $0.noteId.uuidString].joined(separator: "\t")
                }.joined(separator: "\n")
            }

        case "bind", "unbind":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["topic", "page", "cell"])
            let isBinding = action == "bind"
            guard parsed.positionals.count == (isBinding ? 2 : 1) else {
                throw CLIError.usage("Usage: aexus canvas \(action) <canvas-id>\(isBinding ? " <note-id>" : "") (--topic <id> | --page <id> --cell <id>)")
            }
            let id = try CLIContext.parseUUID(parsed.positionals[0], label: "canvas")
            let noteId: UUID?
            if isBinding {
                let existingId = try CLIContext.parseUUID(parsed.positionals[1], label: "note")
                guard let note = try ctx.noteRepository().fetchNote(id: existingId), !note.isDeleted else {
                    throw CLIError.notFound("Note not found: \(existingId.uuidString)")
                }
                noteId = existingId
            } else {
                noteId = nil
            }
            let maps = try ctx.mindMapRepository()
            if var map = try maps.fetchDocument(id: id) {
                guard let raw = parsed.values["topic"] else { throw CLIError.usage("Expected --topic <id>") }
                let topicId = try CLIContext.parseUUID(raw, label: "topic")
                guard let index = map.indexOfNode(id: topicId) else { throw CLIError.notFound("Topic not found: \(topicId)") }
                map.nodes[index].linkedNoteId = noteId
                _ = try maps.saveDocument(map)
                ctx.notifyMutation(entity: "mindmap")
            } else {
                guard let page = parsed.values["page"], let cell = parsed.values["cell"] else {
                    throw CLIError.usage("Expected --page <id> --cell <id>")
                }
                try ctx.drawioRepository().setNoteBinding(diagramId: id, pageId: page, cellId: cell, noteId: noteId)
                ctx.notifyMutation(entity: "drawio")
            }
            ctx.emitSuccess(["canvasId": id.uuidString, "action": action]) { isBinding ? "Linked note" : "Unlinked note" }

        case "create-linked-note":
            try createLinkedNote(args: rest, ctx: ctx)

        case "compile-to-note":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let raw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas compile-to-note <mindmap-id>")
            }
            let id = try CLIContext.parseUUID(raw, label: "mindmap")
            let repository = try ctx.mindMapRepository()
            guard let map = try repository.fetchDocument(id: id) else {
                throw CLIError.notFound("Mind map not found: \(id.uuidString)")
            }
            let note = try repository.createCompiledNote(
                from: map,
                content: MindMapInteropCodec.compileToNoteDocument(map)
            )
            ctx.notifyMutation(entity: "mindmap")
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(note) { "Created note \(note.id.uuidString)\t\(note.title)" }

        case "convert":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["to", "title", "out"], boolFlags: ["save"])
            guard let src = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas convert <id|path|-> --to <mindmap|diagram> [--save] [--title <t>] [--out <path>]")
            }
            guard let toRaw = parsed.values["to"], let targetKind = parseKind(toRaw) else {
                throw CLIError.usage("Missing or invalid --to <mindmap|diagram>.")
            }
            let sourceDoc = try resolveCanvasFromIdOrPath(src, ctx: ctx)
            var converted = AexusCanvasDSL.convert(sourceDoc, to: targetKind)
            if let title = parsed.values["title"], !title.isEmpty {
                converted.title = title
            }
            let formatted = AexusCanvasDSL.format(converted)
            try CLIContext.writeOutputIfNeeded(formatted, outPath: parsed.values["out"])

            if parsed.flags.contains("save") {
                let sourceId = UUID(uuidString: src)
                let source = try sourceId.map { try loadStoredCanvas(id: $0, ctx: ctx) }
                let saved = try saveNewCanvas(converted, folderId: source?.mindMap?.folderId ?? source?.diagram?.folderId, pinned: false, ctx: ctx)
                if let sourceId, sourceDoc.kind != targetKind, let targetId = UUID(uuidString: saved.id) {
                    let fromMap = sourceDoc.kind == .mindmap
                    _ = try ctx.crossLinkRepository().link(
                        sourceKind: .mindMap, sourceId: fromMap ? sourceId : targetId,
                        targetKind: .drawioDiagram, targetId: fromMap ? targetId : sourceId,
                        relation: fromMap ? .compiledTo : .derivedFrom
                    )
                    ctx.notifyMutation(entity: "link")
                }
                ctx.emitSuccess(saved) { "Saved converted [\(saved.kind)] \(saved.id)\t\(saved.title)" }
            } else {
                ctx.emitRawOrJSON(raw: formatted, jsonPayload: converted)
            }

        case "export":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format", "out"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas export <id> [--format dsl|drawio|json|svg|md|xmind|opml] [--out <path>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "canvas")
            let loaded = try loadStoredCanvas(id: id, ctx: ctx)
            let outputExtension = parsed.values["out"].map { URL(fileURLWithPath: $0).pathExtension.lowercased() }
            let fmt = (parsed.values["format"] ?? (["xmind", "opml", "drawio"].contains(outputExtension ?? "") ? outputExtension : nil)
                ?? ctx.parsed.format?.rawValue ?? "dsl").lowercased()
            if fmt == "xmind" {
                let map = loaded.mindMap ?? AexusCanvasDSL.toMindMapDocument(loaded.dsl)
                guard let data = MindMapInteropCodec.exportXmindData(document: map) else {
                    throw CLIError.runtime("Could not create XMind workbook.")
                }
                if let path = parsed.values["out"] {
                    let url = DatabaseManager.resolveEnvironmentPath(path, isDirectory: false)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    ctx.emitSuccess(["id": id.uuidString, "format": fmt, "path": url.path]) { url.path }
                } else if ctx.parsed.json {
                    ctx.emitSuccess(["id": id.uuidString, "format": fmt, "encoding": "base64", "content": data.base64EncodedString()]) { "" }
                } else if !ctx.parsed.quiet {
                    try FileHandle.standardOutput.write(contentsOf: data)
                }
                return
            }
            let output = try renderExportString(doc: loaded.dsl, rawXML: loaded.rawXML, rawMindMap: loaded.mindMap, format: fmt)
            try CLIContext.writeOutputIfNeeded(output, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: output, jsonPayload: ["id": id.uuidString, "format": fmt, "content": output])

        case "import":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind", "title", "folder", "id"])
            guard let pathRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas import <path|-> [--id <uuid>] [--kind mindmap|diagram] [--title <t>] [--folder <id>]")
            }
            let existingId = try parsed.values["id"].map { try CLIContext.parseUUID($0, label: "canvas") }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let file = DatabaseManager.resolveEnvironmentPath(pathRaw, isDirectory: false)
            let fileExtension = pathRaw == "-" ? "" : file.pathExtension.lowercased()
            if ["xmind", "opml", "md", "markdown"].contains(fileExtension) {
                var map = try MindMapInteropCodec.importWorkbook(from: Data(contentsOf: file), filename: file.lastPathComponent)
                map.title = parsed.values["title"] ?? map.title
                let targetKind = try parsed.values["kind"].map { raw in
                    guard let kind = parseKind(raw) else { throw CLIError.usage("Invalid --kind '\(raw)'.") }
                    return kind
                }
                let saved: UnifiedCanvasSummary
                let existingIsDiagram = try existingId.map { try ctx.drawioRepository().fetchDiagram(id: $0) != nil } ?? false
                if targetKind == .diagram || existingIsDiagram {
                    let canvas = AexusCanvasDSL.convert(AexusCanvasDSL.fromMindMapDocument(map), to: .diagram)
                    if let existingId {
                        saved = try updateExistingCanvas(id: existingId, doc: canvas, folderId: folderId, ctx: ctx)
                    } else {
                        saved = try saveNewCanvas(canvas, folderId: folderId, pinned: false, ctx: ctx)
                    }
                } else {
                    let repository = try ctx.mindMapRepository()
                    if let existingId {
                        guard let existing = try repository.fetchDocument(id: existingId) else { throw CLIError.notFound("Canvas not found: \(existingId)") }
                        map.id = existing.id
                        map.createdAt = existing.createdAt
                        map.isFavorite = existing.isFavorite
                        map.folderId = existing.folderId
                    }
                    map.folderId = folderId ?? map.folderId
                    let stored = try repository.saveDocument(map)
                    ctx.notifyMutation(entity: "mindmap")
                    saved = UnifiedCanvasSummary(id: stored.id.uuidString, kind: "mindmap", title: stored.title,
                                                 nodeCount: stored.nodeCount, edgeCount: stored.annotations.relationships.count, updatedAt: stored.updatedAt)
                }
                ctx.emitSuccess(saved) { "Imported [\(saved.kind)] \(saved.id)\t\(saved.title)" }
                return
            }
            let rawText = try CLIContext.readTextInput(filePath: pathRaw)
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

            var doc: CanvasDSLDocument
            var rawDrawio: String?
            let isDrawioExtension = pathRaw.lowercased().hasSuffix(".drawio") || pathRaw.lowercased().hasSuffix(".xml")
            if trimmed.hasPrefix("<mxfile") || trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<mxGraphModel") || isDrawioExtension {
                let parsedXML: XMLDocument
                do {
                    parsedXML = try XMLDocument(xmlString: rawText, options: [])
                } catch {
                    throw CLIError.usage("Invalid or corrupt Draw.io XML: \(error.localizedDescription)")
                }
                let rootName = parsedXML.rootElement()?.name?.lowercased() ?? ""
                guard rootName == "mxfile" || rootName == "mxgraphmodel" else {
                    throw CLIError.usage("Invalid Draw.io XML root element '<\(rootName)>': expected <mxfile> or <mxGraphModel>.")
                }
                do {
                    doc = try AexusCanvasDSL.parseDrawioXML(rawText)
                    rawDrawio = rawText
                } catch {
                    throw CLIError.usage("Invalid or corrupt Draw.io XML: \(error.localizedDescription)")
                }
            } else if trimmed.hasPrefix("{") {
                doc = try AexusCanvasDSL.parseMindMapJSON(Data(rawText.utf8))
            } else {
                doc = try unwrapDSLResult(AexusCanvasDSL.parse(rawText))
            }
            if let kRaw = parsed.values["kind"] {
                guard let k = parseKind(kRaw) else {
                    throw CLIError.usage("Invalid --kind '\(kRaw)'.")
                }
                doc = AexusCanvasDSL.convert(doc, to: k)
            }
            if let t = parsed.values["title"], !t.isEmpty {
                doc.title = t
            }
            let saved: UnifiedCanvasSummary
            if let targetId = existingId {
                saved = try updateExistingCanvas(id: targetId, doc: doc, folderId: folderId, ctx: ctx, originalXML: rawDrawio)
            } else {
                saved = try saveNewCanvas(doc, folderId: folderId, pinned: false, ctx: ctx, originalXML: rawDrawio)
            }
            ctx.emitSuccess(saved) { "Imported [\(saved.kind)] \(saved.id)\t\(saved.title)" }

        case "render":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out"], boolFlags: ["dark"])
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas render <id|path|-> [--dark] [--out <path>]")
            }
            let doc = try resolveCanvasFromIdOrPath(target, ctx: ctx)
            let svg = AexusCanvasDSL.renderSVG(doc, isDark: parsed.flags.contains("dark"))
            try CLIContext.writeOutputIfNeeded(svg, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: svg, jsonPayload: ["title": doc.title, "kind": doc.kind.rawValue, "svg": svg])

        case "diff":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard parsed.positionals.count >= 2 else {
                throw CLIError.usage("Usage: aexus canvas diff <lhsIdOrPath> <rhsIdOrPath>")
            }
            let lhs = try resolveCanvasFromIdOrPath(parsed.positionals[0], ctx: ctx)
            let rhs = try resolveCanvasFromIdOrPath(parsed.positionals[1], ctx: ctx)
            let diff = AexusCanvasDSL.diff(lhs, rhs)
            ctx.emitSuccess(diff) { diff.summaryText() }

        case "validate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas validate <path|->")
            }
            let text = try CLIContext.readTextInput(filePath: target)
            switch AexusCanvasDSL.parse(text) {
            case .success(let doc):
                let formatted = AexusCanvasDSL.format(doc)
                ctx.emitSuccess(["valid": AnyEncodable(true), "kind": AnyEncodable(doc.kind.rawValue), "title": AnyEncodable(doc.title), "nodes": AnyEncodable(doc.nodes.count), "edges": AnyEncodable(doc.edges.count)]) {
                    "Valid \(doc.kind.rawValue) DSL: \"\(doc.title)\" (\(formatted.split(separator: "\n").count) lines)"
                }
            case .failure(let diags):
                throw CLIError.usage(
                    diags.map { $0.errorDescription ?? $0.message }.joined(separator: "\n"),
                    code: "dsl_validation_error",
                    details: AnyEncodable(diags)
                )
            }

        case "template":
            try runTemplate(args: rest, ctx: ctx)

        case "dsl":
            try runDSLSubcommand(args: rest, ctx: ctx)

        default:
            throw CLIError.usage("Unknown canvas action '\(action)'. Run 'aexus canvas --help'.")
        }
    }

    // MARK: - Template & DSL Sub-Namespace

    private static func runTemplate(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(
            args,
            valueOptions: ["title", "out"],
            multiValueOptions: ["var"],
            boolFlags: ["list", "create"]
        )
        if parsed.flags.contains("list") || parsed.positionals.isEmpty || parsed.positionals.first == "list" {
            let list = AexusCanvasDSL.availableTemplates().map {
                ["name": $0.rawValue, "kind": $0.kind.rawValue, "description": $0.description]
            }
            ctx.emitSuccess(list) {
                AexusCanvasDSL.availableTemplates().map { "\($0.rawValue)\t[\($0.kind.rawValue)]\t\($0.description)" }.joined(separator: "\n")
            }
            return
        }

        let name = parsed.positionals[0]
        guard AexusCanvasDSL.availableTemplates().contains(where: { $0.rawValue.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw CLIError.notFound("Unknown canvas template '\(name)'.")
        }
        let vars = parseKeyValues(parsed.multiValues["var"] ?? [])
        var doc = try unwrapDSLResult(AexusCanvasDSL.applyTemplate(name, variables: vars))
        if let title = parsed.values["title"], !title.isEmpty {
            doc.title = title
        }
        let dslText = AexusCanvasDSL.format(doc)
        try CLIContext.writeOutputIfNeeded(dslText, outPath: parsed.values["out"])

        if parsed.flags.contains("create") {
            let saved = try saveNewCanvas(doc, folderId: nil, pinned: false, ctx: ctx)
            ctx.emitSuccess(saved) { "Created [\(saved.kind)] \(saved.id)\t\(saved.title)" }
        } else {
            ctx.emitRawOrJSON(raw: dslText, jsonPayload: ["template": AnyEncodable(name), "dsl": AnyEncodable(dslText), "document": AnyEncodable(doc)])
        }
    }

    private static func runDSLSubcommand(args: [String], ctx: CLIContext) throws {
        guard let sub = args.first?.lowercased() else {
            throw CLIError.usage("Usage: aexus canvas dsl {parse|format|diff|validate|template|compile|svg}")
        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "templates":
            try runTemplate(args: ["list"] + rest, ctx: ctx)
        case "template":
            try runTemplate(args: rest, ctx: ctx)
        case "validate", "parse":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas dsl \(sub) <path|->")
            }
            let text = try CLIContext.readTextInput(filePath: target)
            let doc = try unwrapDSLResult(AexusCanvasDSL.parse(text))
            ctx.emitSuccess(doc) {
                "Parsed \(doc.kind.rawValue) '\(doc.title)': \(doc.nodes.count) top-level nodes, \(doc.groups.count) groups, \(doc.edges.count) edges"
            }
        case "format":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out"])
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas dsl format <path|-> [--out <path>]")
            }
            let text = try CLIContext.readTextInput(filePath: target)
            let doc = try unwrapDSLResult(AexusCanvasDSL.parse(text))
            let formatted = AexusCanvasDSL.format(doc)
            try CLIContext.writeOutputIfNeeded(formatted, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: formatted, jsonPayload: ["dsl": formatted])
        case "diff":
            try run(args: ["diff"] + rest, ctx: ctx)
        case "svg":
            try run(args: ["render"] + rest, ctx: ctx)
        case "compile":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["to", "out"])
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus canvas dsl compile <path|-> --to <drawio|mindmap|svg|dsl> [--out <path>]")
            }
            let to = (parsed.values["to"] ?? "drawio").lowercased()
            let doc = try resolveCanvasFromIdOrPath(target, ctx: ctx)
            let out: String
            switch to {
            case "drawio", "xml":
                out = AexusCanvasDSL.toDrawioXML(doc)
            case "mindmap", "json":
                out = String(data: AexusCanvasDSL.toMindMapJSON(doc), encoding: .utf8) ?? "{}"
            case "svg":
                out = AexusCanvasDSL.renderSVG(doc)
            case "dsl":
                out = AexusCanvasDSL.format(doc)
            default:
                throw CLIError.usage("Unsupported compile target '\(to)'. Expected: drawio, mindmap, svg, dsl.")
            }
            try CLIContext.writeOutputIfNeeded(out, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: out, jsonPayload: ["to": to, "output": out])
        default:
            throw CLIError.usage("Unknown canvas dsl subcommand '\(sub)'.")
        }
    }

    // MARK: - Helpers

    private static func flattenedNodeCount(_ nodes: [CanvasDSLNode]) -> Int {
        nodes.reduce(0) { $0 + 1 + flattenedNodeCount($1.children) }
    }

    private static func parseKind(_ raw: String) -> CanvasDSLKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mindmap", "mind_map", "xmind": return .mindmap
        case "diagram", "drawio", "flowchart": return .diagram
        default: return nil
        }
    }

    private static func parseKeyValues(_ rawItems: [String]) -> [String: String] {
        var dict: [String: String] = [:]
        for item in rawItems {
            if let eq = item.firstIndex(of: "=") {
                let k = String(item[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
                let v = String(item[item.index(after: eq)...])
                if !k.isEmpty { dict[k] = v }
            }
        }
        return dict
    }

    private static func unwrapDSLResult<T>(_ result: Result<T, [CanvasDSLDiagnostic]>) throws -> T {
        switch result {
        case .success(let value):
            return value
        case .failure(let diags):
            throw CLIError.usage(
                diags.map { $0.errorDescription ?? $0.message }.joined(separator: "\n"),
                code: "dsl_validation_error",
                details: AnyEncodable(diags)
            )
        }
    }

    private static func loadStoredCanvas(
        id: UUID,
        ctx: CLIContext
    ) throws -> (dsl: CanvasDSLDocument, rawXML: String?, mindMap: MindMapDocument?, diagram: DrawioDiagram?) {
        let mmRepo = try ctx.mindMapRepository()
        if let mm = try mmRepo.fetchDocument(id: id) {
            return (AexusCanvasDSL.fromMindMapDocument(mm), nil, mm, nil)
        }
        let dRepo = try ctx.drawioRepository()
        if let d = try dRepo.fetchDiagram(id: id) {
            var dsl = try AexusCanvasDSL.parseDrawioXML(d.xmlContent, noteBindings: dRepo.fetchBindings(forDiagram: id))
            dsl.title = d.title
            return (dsl, d.xmlContent, nil, d)
        }
        throw CLIError.notFound("Canvas not found: \(id.uuidString)")
    }

    private static func resolveCanvasFromIdOrPath(_ idOrPath: String, ctx: CLIContext) throws -> CanvasDSLDocument {
        if idOrPath != "-", let uuid = UUID(uuidString: idOrPath) {
            return try loadStoredCanvas(id: uuid, ctx: ctx).dsl
        }
        if idOrPath != "-" {
            let url = DatabaseManager.resolveEnvironmentPath(idOrPath, isDirectory: false)
            if ["xmind", "opml", "md", "markdown"].contains(url.pathExtension.lowercased()) {
                return AexusCanvasDSL.fromMindMapDocument(
                    try MindMapInteropCodec.importWorkbook(from: Data(contentsOf: url), filename: url.lastPathComponent)
                )
            }
        }
        let rawText = try CLIContext.readTextInput(filePath: idOrPath)
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<mxfile") || trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<mxGraphModel") {
            do {
                return try AexusCanvasDSL.parseDrawioXML(rawText)
            } catch {
                throw CLIError.usage("Invalid or corrupt Draw.io XML: \(error.localizedDescription)")
            }
        } else if trimmed.hasPrefix("{") {
            return try AexusCanvasDSL.parseMindMapJSON(Data(rawText.utf8))
        } else {
            return try unwrapDSLResult(AexusCanvasDSL.parse(rawText))
        }
    }

    private static func saveNewCanvas(
        _ doc: CanvasDSLDocument,
        folderId: UUID?,
        pinned: Bool,
        ctx: CLIContext,
        originalXML: String? = nil
    ) throws -> UnifiedCanvasSummary {
        if doc.kind == .mindmap {
            let mmRepo = try ctx.mindMapRepository()
            var model = AexusCanvasDSL.toMindMapDocument(doc)
            model.folderId = folderId
            model.isFavorite = pinned
            let saved = try mmRepo.saveDocument(model, preserveUpdatedAt: true)
            ctx.notifyMutation(entity: "mindmap")
            return UnifiedCanvasSummary(
                id: saved.id.uuidString,
                kind: "mindmap",
                title: saved.title,
                nodeCount: saved.nodeCount,
                edgeCount: saved.annotations.relationships.count,
                updatedAt: saved.updatedAt
            )
        } else {
            let dRepo = try ctx.drawioRepository()
            let xml = originalXML ?? AexusCanvasDSL.toDrawioXML(doc)
            let svg = AexusCanvasDSL.renderSVG(doc)
            let created = try dRepo.createDiagram(
                title: doc.title,
                folderId: folderId,
                xmlContent: xml,
                svgPreview: svg,
                isPinned: pinned,
                autoBindNewNodes: false,
                indexBindings: true
            )
            ctx.notifyMutation(entity: "drawio")
            return UnifiedCanvasSummary(
                id: created.id.uuidString,
                kind: "diagram",
                title: created.title,
                nodeCount: created.nodeCount,
                edgeCount: created.edgeCount,
                updatedAt: created.updatedAt
            )
        }
    }

    private static func updateExistingCanvas(
        id: UUID,
        doc: CanvasDSLDocument,
        folderId: UUID?,
        ctx: CLIContext,
        originalXML: String? = nil
    ) throws -> UnifiedCanvasSummary {
        let mmRepo = try ctx.mindMapRepository()
        if let existingMM = try mmRepo.fetchDocument(id: id) {
            let normalized = doc.kind == .mindmap ? doc : AexusCanvasDSL.convert(doc, to: .mindmap)
            var updated = AexusCanvasDSL.toMindMapDocument(normalized)
            updated.id = existingMM.id
            updated.folderId = folderId ?? existingMM.folderId
            updated.isFavorite = existingMM.isFavorite
            updated.createdAt = existingMM.createdAt
            let saved = try mmRepo.saveDocument(updated, preserveUpdatedAt: false)
            ctx.notifyMutation(entity: "mindmap")
            return UnifiedCanvasSummary(
                id: saved.id.uuidString,
                kind: "mindmap",
                title: saved.title,
                nodeCount: saved.nodeCount,
                edgeCount: saved.annotations.relationships.count,
                updatedAt: saved.updatedAt
            )
        }
        let dRepo = try ctx.drawioRepository()
        if var existingDiagram = try dRepo.fetchDiagram(id: id) {
            let normalized = doc.kind == .diagram ? doc : AexusCanvasDSL.convert(doc, to: .diagram)
            let previousXML = existingDiagram.xmlContent
            existingDiagram.title = normalized.title
            if let folderId { existingDiagram.folderId = folderId }
            existingDiagram.xmlContent = try originalXML ?? AexusCanvasDSL.applyingDrawioDSL(normalized, to: previousXML)
            let indexBindings = originalXML != nil || existingDiagram.xmlContent != previousXML
            if indexBindings {
                existingDiagram.svgPreview = AexusCanvasDSL.renderSVG(try AexusCanvasDSL.parseDrawioXML(existingDiagram.xmlContent))
            }
            let saved = try dRepo.saveDiagram(existingDiagram, indexBindings: indexBindings)
            ctx.notifyMutation(entity: "drawio")
            return UnifiedCanvasSummary(
                id: saved.id.uuidString,
                kind: "diagram",
                title: saved.title,
                nodeCount: saved.nodeCount,
                edgeCount: saved.edgeCount,
                updatedAt: saved.updatedAt
            )
        }
        throw CLIError.notFound("Canvas not found: \(id.uuidString)")
    }

    private static func createLinkedNote(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["topic", "page", "cell", "title", "body"])
        guard let idRaw = parsed.positionals.first else {
            throw CLIError.usage("Usage: aexus canvas create-linked-note <canvas-id> (--topic <id> | --page <id> --cell <id>) [--title <t>] [--body <md>]")
        }
        let id = try CLIContext.parseUUID(idRaw, label: "canvas")
        let maps = try ctx.mindMapRepository()
        let diagrams = try ctx.drawioRepository()
        let notes = try ctx.noteRepository()
        let existingNoteId: UUID?
        let folderId: UUID?
        let defaultTitle: String
        let defaultBody: String
        let kind: String
        let bind: (UUID) throws -> Void
        if var map = try maps.fetchDocument(id: id) {
            guard let raw = parsed.values["topic"] else { throw CLIError.usage("Expected --topic <id>") }
            let topicId = try CLIContext.parseUUID(raw, label: "topic")
            guard let index = map.indexOfNode(id: topicId) else { throw CLIError.notFound("Topic not found: \(topicId)") }
            existingNoteId = map.nodes[index].linkedNoteId
            folderId = map.folderId
            defaultTitle = map.nodes[index].displayTitle
            defaultBody = map.nodes[index].noteText
            kind = "mindmap"
            bind = { noteId in
                map.nodes[index].linkedNoteId = noteId
                _ = try maps.saveDocument(map)
            }
        } else {
            guard let page = parsed.values["page"], let cell = parsed.values["cell"] else {
                throw CLIError.usage("Expected --page <id> --cell <id>")
            }
            guard let diagram = try diagrams.fetchDiagram(id: id),
                  let label = try diagrams.shapeLabel(diagramId: id, pageId: page, cellId: cell) else {
                throw CLIError.notFound("Draw.io shape not found: \(page) / \(cell)")
            }
            existingNoteId = try diagrams.fetchBindings(forDiagram: id).first { $0.pageId == page && $0.cellId == cell }?.noteId
            folderId = diagram.folderId
            defaultTitle = label.isEmpty ? "Untitled Note" : label
            defaultBody = ""
            kind = "diagram"
            bind = { noteId in
                try diagrams.setNoteBinding(diagramId: id, pageId: page, cellId: cell, noteId: noteId)
            }
        }
        if let existingNoteId, let note = try notes.fetchNote(id: existingNoteId), !note.isDeleted {
            ctx.emitSuccess(["noteId": note.id.uuidString, "canvasId": id.uuidString]) { "Linked note \(note.id.uuidString)" }
            return
        }
        let title = parsed.values["title"] ?? defaultTitle
        let body = parsed.values["body"] ?? defaultBody
        let document = ImportExportService().parseMarkdown("# \(title)\n\n\(body)")
        let note = try notes.createNote(inFolder: folderId, title: title, document: document)
        do {
            try bind(note.id)
        } catch {
            try? notes.permanentlyDeleteNote(id: note.id)
            throw error
        }
        ctx.notifyMutation(entity: kind == "diagram" ? "drawio" : kind)
        ctx.notifyMutation(entity: "note")
        ctx.emitSuccess(["noteId": note.id.uuidString, "canvasId": id.uuidString]) { "Created linked note \(note.id.uuidString)" }
    }

    private static func noteBindings(id: UUID, backlinks: Bool, ctx: CLIContext) throws -> [CanvasBinding] {
        let maps = try ctx.mindMapRepository()
        let diagrams = try ctx.drawioRepository()
        let workbooks = backlinks ? try maps.fetchDocuments(linkedNoteId: id) : try [maps.fetchDocument(id: id)].compactMap { $0 }
        let topics = workbooks.flatMap { map in
            map.nodes.compactMap { topic -> CanvasBinding? in
                guard let noteId = topic.linkedNoteId, !backlinks || noteId == id else { return nil }
                return CanvasBinding(canvasId: map.id, canvasTitle: map.title, kind: "mindmap",
                                     itemTitle: topic.displayTitle, noteId: noteId, topicId: topic.id)
            }
        }
        if backlinks {
            let compiledMaps = try ctx.crossLinkRepository().links(for: .note, id: id)
                .filter { $0.sourceKind == .mindMap && $0.targetId == id && $0.relationType == CrossLinkRelationType.compiledTo.rawValue }
                .compactMap { link -> CanvasBinding? in
                    guard let map = try maps.fetchDocument(id: link.sourceId) else { return nil }
                    return CanvasBinding(canvasId: map.id, canvasTitle: map.title, kind: "mindmap", itemTitle: map.title, noteId: id)
                }
            return topics + compiledMaps + (try diagrams.fetchDiagramBacklinks(forNote: id)).map {
                CanvasBinding(canvasId: $0.diagramId, canvasTitle: $0.diagramTitle, kind: "diagram",
                              itemTitle: $0.cellLabel, noteId: $0.noteId, pageId: $0.pageId, cellId: $0.cellId)
            }
        }
        if !workbooks.isEmpty { return topics }
        guard let diagram = try diagrams.fetchDiagram(id: id) else {
            throw CLIError.notFound("Canvas not found: \(id.uuidString)")
        }
        return try diagrams.fetchBindings(forDiagram: id).map {
            CanvasBinding(canvasId: id, canvasTitle: diagram.title, kind: "diagram",
                          itemTitle: $0.cellLabel, noteId: $0.noteId, pageId: $0.pageId, cellId: $0.cellId)
        }
    }

    private static func renderExportString(
        doc: CanvasDSLDocument,
        rawXML: String?,
        rawMindMap: MindMapDocument?,
        format: String
    ) throws -> String {
        switch format {
        case "dsl":
            return AexusCanvasDSL.format(doc)
        case "xml", "drawio":
            return rawXML ?? AexusCanvasDSL.toDrawioXML(doc)
        case "json":
            if let rawMindMap {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .secondsSince1970
                return String(data: try enc.encode(rawMindMap), encoding: .utf8) ?? "{}"
            } else {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                return String(data: try enc.encode(doc), encoding: .utf8) ?? "{}"
            }
        case "svg":
            return AexusCanvasDSL.renderSVG(doc)
        case "md", "markdown":
            return renderMarkdownOutline(doc)
        case "opml":
            return MindMapInteropCodec.exportOPML(document: rawMindMap ?? AexusCanvasDSL.toMindMapDocument(doc))
        default:
            throw CLIError.usage("Unsupported text export format '\(format)'. Expected: dsl, drawio, json, svg, md, opml.")
        }
    }

    private static func emitCanvasRepresentation(
        doc: CanvasDSLDocument,
        rawXML: String?,
        rawMindMap: MindMapDocument?,
        id: UUID,
        format: String,
        ctx: CLIContext
    ) throws {
        if ctx.parsed.json {
            ctx.emitSuccess(doc) { "" }
            return
        }
        let text = try renderExportString(doc: doc, rawXML: rawXML, rawMindMap: rawMindMap, format: format)
        ctx.emitRawOrJSON(raw: text, jsonPayload: doc)
    }

    private static func renderMarkdownOutline(_ doc: CanvasDSLDocument) -> String {
        var lines = ["# \(doc.title)", ""]
        if doc.kind == .mindmap {
            func emitNode(_ node: CanvasDSLNode, depth: Int) {
                let indent = String(repeating: "  ", count: depth)
                lines.append("\(indent)- \(node.title)")
                if !node.noteText.isEmpty {
                    lines.append("\(indent)  > \(node.noteText.replacingOccurrences(of: "\n", with: " "))")
                }
                for child in node.children {
                    emitNode(child, depth: depth + 1)
                }
            }
            for root in doc.nodes { emitNode(root, depth: 0) }
        } else {
            for g in doc.groups {
                lines.append("## Group: \(g.label)")
            }
            for n in doc.nodes {
                lines.append("- **\(n.title)** (`\(n.id)`)")
            }
            for e in doc.edges {
                let lbl = e.label.isEmpty ? "" : " (\(e.label))"
                lines.append("- \(e.sourceId) -> \(e.targetId)\(lbl)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
