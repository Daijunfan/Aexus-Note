import Foundation
import AexusCore
import AexusGraph

enum WorkspaceAndLinkCommands {
    static let workspaceHelp = [
        "USAGE:\n  aexus workspace <action> [options]\n\nBLOCK PAGES:\n  pages [--tree] [--deleted]\n  page-get <id> [--format md|json|text]",
        "  page-create --title <t> [--body <md>] [--file <path|->] [--parent <id>] [--favorite]",
        "  page-update <id> [--title <t>] [--body <md>] [--append <md>] [--favorite <true|false>]\n                   [--full-width <true|false>] [--small-text <true|false>] [--font default|serif|mono]\n                   [--cover <preset|none>] [--icon <symbol|emoji>] [--description <text>]\n                   [--property <key=value>]... [--remove-property <key>]...\n                   Cover presets: \(BlockPageCoverPreset.allCases.map(\.rawValue).joined(separator: ", ")).",
        "  page-delete <id> [--permanent]\n  page-duplicate <id>                         Duplicate a Block Page and all its Notes and Block Page descendants",
        "  page-to-note <pageId>                        Create or synchronize its linked Notes document\n  page-from-note <noteId> [--parent <pageId>] [--password <pw>]",
        "  page-to-mindmap <pageId>                     Compile and embed a linked MindMap\n  page-embed-db <pageId> [--title <title>]     Create and embed a structured database",
        "  templates                                   List built-in and saved Block Page templates\n  template-apply <templateId> [--title <t>] [--parent <pageId> | --page <pageId>]\n\nDATABASES & ITEMS:\n  db-list",
        "  db-create --title <t> [--view list|board|table|calendar|gallery] [--columns <a,b,c>]\n  db-update <id> [--title <t>] [--view list|board|table|calendar|gallery] [--property <name:type>]...\n    For select and multiSelect properties, add choices as 'Status:select=Draft,Ready'.",
        "  db-delete <id>                            Delete the database and its items\n  db-views <dbId>\n  db-view <dbId> [--view <name|type|id>] [--file <path|->]\n    Omitted view uses the active tab; JSON edits accept filterGroup, sortRules, groupBy, and showCompleted.",
        "  db-view-items <dbId> [--view <name|type|id>]\n  db-items <dbId>\n  db-item-add <dbId> --title <t> [--column <colIdOrName>] [--notes <n>] [--priority none|low|medium|high]\n                       [--due-date <YYYY-MM-DD|ISO-8601>]",
        "  db-item-update <itemId> [--title <t>] [--notes <n>] [--completed <true|false>] [--priority none|low|medium|high]\n                          [--property <name-or-id=value>]... [--due-date <YYYY-MM-DD|ISO-8601|none>]\n                          [--flagged <true|false>] [--linked-note <noteId|none>]",
        "  db-item-move <itemId> --column <colIdOrName>\n  db-item-delete <itemId>\n  db-subtask add <itemId> --title <t>\n  db-subtask check <itemId> <subtaskId> [--completed <true|false>]\n  db-subtask rename <itemId> <subtaskId> --title <t>\n  db-subtask remove <itemId> <subtaskId>\n",
        "Save a view with a partial JSON file. Omitted keys retain their existing values.\n  aexus workspace db-view <dbId> --view table --file ./view.json\n  {\"filterGroup\":{\"rules\":[{\"field\":\"title\",\"op\":\"contains\",\"value\":\"Release\"}]},\n   \"sortRules\":[{\"field\":\"dueDate\",\"ascending\":true}],\"groupBy\":{\"field\":\"status\"}}"
    ].joined(separator: "\n")

    static let linkHelp = [
        "USAGE:\n  aexus link <action> [options]\n\nACTIONS:\n  list [--kind <kind> --id <uuid> [--sub <anchor>] | --entity <aexus://...>]",
        "  add --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...> [--relation <type>]",
        "  remove [--id] <linkId|sourceUUID->targetUUID> | --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...>",
        "  graph [--layout force|radial|hierarchy] [--focus <noteId> --depth 1|2|3]\n        [--folder <folderId>] [--search <title|tag|folder>] [--shared-tags] [--no-cross-links]",
        "  graph --kind <kind> --id <uuid> [--sub <anchor>] [same graph options]\n  graph --entity <aexus://...> [same graph options]\n",
        "A mind-map topic can be scoped with --kind mindMapNode --id <topic UUID> or\nwith --kind mindMap --id <map UUID> --sub <topic UUID>.\n",
        "Whole-note references appear in the graph and the source note. Removing one by endpoint\nor by its sourceUUID->targetUUID ID unlinks the note and keeps readable text in the body.\nRemoving a cross-link by UUID deletes that exact stored record."
    ].joined(separator: "\n")

    private static func resolveAction(_ args: [String], help: String, name: String, ctx: CLIContext) throws -> (String, [String])? {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(help); return nil }
            throw CLIError.usage("Missing \(name) action. Run 'aexus \(name) --help'.")
        }
        if ctx.parsed.help { print(help); return nil }
        return (action, Array(args.dropFirst()))
    }
    private static func posUUID(_ positionals: [String], label: String, usage: String) throws -> UUID {
        guard let raw = positionals.first else { throw CLIError.usage("Usage: \(usage)") }
        return try CLIContext.parseUUID(raw, label: label)
    }
    private static func requirePage(_ id: UUID, repo: BlockPageRepository) throws -> BlockPage {
        guard let p = try repo.fetchPage(id: id) else { throw CLIError.notFound("Block page not found: \(id.uuidString)") }; return p
    }
    private static func requireDB(_ id: UUID, repo: WorkspaceRepository) throws -> WorkspaceDatabase {
        guard let d = try repo.fetchDatabase(id: id) else { throw CLIError.notFound("Workspace database not found: \(id.uuidString)") }; return d
    }
    private static func requireItem(_ id: UUID, repo: WorkspaceRepository) throws -> WorkspaceItem {
        guard let i = try repo.fetchItem(id: id) else { throw CLIError.notFound("Workspace item not found: \(id.uuidString)") }; return i
    }

    static func runWorkspace(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: workspaceHelp, name: "workspace", ctx: ctx) else { return }
        let bpRepo = try ctx.blockPageRepository(), wsRepo = try ctx.workspaceRepository()

        switch action {
        case "pages":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["tree", "deleted"]), showDeleted = parsed.flags.contains("deleted")
            let pages = showDeleted ? try bpRepo.fetchDeletedPages() : try bpRepo.fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
            if parsed.flags.contains("tree") && !showDeleted {
                let tree = BlockPageRepository.buildPageTree(from: pages)
                ctx.emitSuccess(pages) {
                    if tree.isEmpty { return "No block pages." }
                    var out: [String] = []
                    func walk(_ n: BlockPageTreeNode, depth: Int) {
                        out.append("\(String(repeating: "  ", count: depth))- \(n.page.id.uuidString)\t\(n.page.displayTitle)")
                        for c in n.children { walk(c, depth: depth + 1) }
                    }
                    for root in tree { walk(root, depth: 0) }
                    return out.joined(separator: "\n")
                }
            } else {
                ctx.emitSuccess(pages) { pages.isEmpty ? "No block pages." : pages.map { "\($0.id.uuidString)\t\($0.displayTitle)\($0.isFavorite ? " ★" : "")\tparent:\($0.parentPageId?.uuidString ?? "root")" }.joined(separator: "\n") }
            }
        case "page-get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format"])
            let page = try requirePage(try posUUID(parsed.positionals, label: "block page", usage: "aexus workspace page-get <id> [--format md|json|text]"), repo: bpRepo)
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "text").lowercased()
            switch fmt {
            case "md", "markdown": ctx.emitRawOrJSON(raw: page.toMarkdown(), jsonPayload: page)
            case "json": try ctx.emitJSONRepresentation(page)
            case "text", "txt": ctx.emitSuccess(page) { "ID:    \(page.id.uuidString)\nTitle: \(page.displayTitle)\n---\n\(page.plainText)" }
            default: throw CLIError.usage("Unsupported block page format '\(fmt)'. Expected: text, md, json.")
            }
        case "page-create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "body", "file", "parent", "folder"], boolFlags: ["favorite"])
            guard let title = parsed.values["title"] ?? parsed.positionals.first, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus workspace page-create --title <t> [--body <md>] [--file <path|->] [--parent <id>] [--favorite]")
            }
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent page") }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let blocks: [PageBlock] = try parsed.values["file"].map { BlockTreeEngine.parseMarkdown(try CLIContext.readTextInput(filePath: $0)) }
                ?? parsed.values["body"].map(BlockTreeEngine.parseMarkdown) ?? [.paragraph("")]
            let page = try bpRepo.createPage(title: title, parentPageId: parentId, folderId: folderId, isFavorite: parsed.flags.contains("favorite"), blocks: blocks)
            ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(page) { "\(page.id.uuidString)\t\(page.displayTitle)" }
        case "page-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "body", "file", "append", "favorite", "full-width", "small-text", "font", "cover", "icon", "description"], multiValueOptions: ["property", "remove-property"])
            var page = try requirePage(try posUUID(parsed.positionals, label: "block page", usage: "aexus workspace page-update <id> [options]. Run 'aexus workspace --help'."), repo: bpRepo)
            if let v = parsed.values["title"] { page.title = v }
            if let v = parsed.values["favorite"] { page.isFavorite = try CLIContext.parseBool(v, flag: "favorite") }
            if let v = parsed.values["full-width"] { page.isFullWidth = try CLIContext.parseBool(v, flag: "full-width") }
            if let v = parsed.values["small-text"] { page.isSmallText = try CLIContext.parseBool(v, flag: "small-text") }
            if let font = parsed.values["font"] {
                guard let s = BlockPageFontStyle(rawValue: font.lowercased()) else { throw CLIError.usage("Invalid --font '\(font)'. Expected default, serif, or mono.") }
                page.fontStyle = s
            }
            if let cover = parsed.values["cover"] {
                if cover.lowercased() == "none" { page.coverStyle = nil }
                else if let p = BlockPageCoverPreset(rawValue: cover.lowercased()) { page.coverStyle = p.rawValue }
                else { throw CLIError.usage("Invalid --cover '\(cover)'. Run 'aexus workspace --help' for presets.") }
            }
            if let icon = parsed.values["icon"] { page.icon = icon.isEmpty ? "doc.richtext" : icon }
            if let desc = parsed.values["description"] { page.pageDescription = desc }
            for prop in parsed.multiValues["property", default: []] {
                guard let sep = prop.firstIndex(of: "=") else { throw CLIError.usage("--property expects key=value.") }
                page.properties[try pagePropertyKey(String(prop[..<sep]))] = String(prop[prop.index(after: sep)...])
            }
            for prop in parsed.multiValues["remove-property", default: []] { page.properties.removeValue(forKey: try pagePropertyKey(prop)) }
            if let fp = parsed.values["file"] { page.blocks = BlockTreeEngine.parseMarkdown(try CLIContext.readTextInput(filePath: fp)) }
            else if let body = parsed.values["body"] { page.blocks = BlockTreeEngine.parseMarkdown(body) }
            else if let append = parsed.values["append"] { page.blocks.append(contentsOf: BlockTreeEngine.parseMarkdown(append)) }
            let saved = try bpRepo.savePage(page)
            ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.displayTitle)" }
        case "page-to-note", "page-from-note", "page-to-mindmap", "page-embed-db", "templates", "template-apply":
            try runPageBridge(action, args: rest, pages: bpRepo, ctx: ctx)
        case "page-duplicate":
            let id = try posUUID(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, label: "block page", usage: "aexus workspace page-duplicate <id>")
            guard let page = try bpRepo.fetchPage(id: id), !page.isDeleted, !page.isTemplate, !page.isSyncedSource else { throw CLIError.notFound("Block page not found: \(id.uuidString)") }
            let copy = try requirePage(try PageTreeRepository(notes: ctx.noteRepository()).duplicateSubtree(.init(kind: .notion, id: id)).id, repo: bpRepo)
            ctx.notifyMutation(entity: "page_tree"); ctx.notifyMutation(entity: "workspace_database"); ctx.emitSuccess(copy) { "\(copy.id.uuidString)\t\(copy.displayTitle)" }
        case "page-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["permanent"]), permanent = parsed.flags.contains("permanent")
            let id = try posUUID(parsed.positionals, label: "block page", usage: "aexus workspace page-delete <id> [--permanent]")
            _ = try requirePage(id, repo: bpRepo)
            if permanent { try bpRepo.permanentlyDeletePage(id: id) } else { try bpRepo.trashPage(id: id) }
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(["deletedId": AnyEncodable(id.uuidString), "permanent": AnyEncodable(permanent)]) { "Deleted block page \(id.uuidString)" }
        case "db-list":
            _ = try CLIArgumentParser.parseSubcommandArgs(rest)
            let dbs = try wsRepo.fetchDatabases()
            ctx.emitSuccess(dbs) {
                dbs.isEmpty ? "No workspace databases." : dbs.map { db in
                    let cols = db.sortedColumns.map(\.name).joined(separator: ", ")
                    let props = db.properties.isEmpty ? "" : "\tproperties:[\(db.properties.map { "\($0.name):\($0.type.rawValue)" }.joined(separator: ", "))]"
                    return "\(db.id.uuidString)\t\(db.title)\tview:\(db.defaultViewType.rawValue)\tcols:[\(cols)]\(props)"
                }.joined(separator: "\n")
            }
        case "db-create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "view", "columns", "folder"])
            guard let title = parsed.values["title"] ?? parsed.positionals.first, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus workspace db-create --title <t> [--view list|board|table|calendar|gallery] [--columns <a,b,c>]")
            }
            let viewType: DatabaseViewType
            if let rawView = parsed.values["view"]?.lowercased() {
                guard let v = DatabaseViewType(rawValue: rawView) else { throw CLIError.usage("Invalid --view '\(rawView)'. Expected: list, board, table, calendar, gallery.") }
                viewType = v
            } else { viewType = .board }
            let columns: [KanbanColumn]
            if let colsRaw = parsed.values["columns"] {
                let names = colsRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard !names.isEmpty else { throw CLIError.usage("--columns cannot be empty.") }
                columns = names.enumerated().map { i, n in KanbanColumn(name: n, sortOrder: i, isCompletedStage: i == names.count - 1 && (n.lowercased().contains("done") || n.lowercased().contains("complete"))) }
            } else { columns = WorkspaceDatabase.defaultColumns() }
            let saved = try wsRepo.saveDatabase(WorkspaceDatabase(title: title, folderId: try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }, columns: columns, defaultViewType: viewType))
            ctx.notifyMutation(entity: "workspace_database"); ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }
        case "db-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "view"], multiValueOptions: ["property"]), props = parsed.multiValues["property", default: []]
            guard let rawId = parsed.positionals.first, !parsed.values.isEmpty || !props.isEmpty else {
                throw CLIError.usage("Usage: aexus workspace db-update <id> [--title <t>] [--view <type>] [--property <name:type>]...")
            }
            var db = try requireDB(try CLIContext.parseUUID(rawId, label: "database"), repo: wsRepo)
            if let title = parsed.values["title"] { db.title = title }
            if let rawView = parsed.values["view"] {
                guard let v = DatabaseViewType(rawValue: rawView.lowercased()) else { throw CLIError.usage("Invalid --view '\(rawView)'. Expected \(DatabaseViewType.allCases.map(\.rawValue).joined(separator: ", ")).") }
                db.defaultViewType = v
            }
            for spec in props {
                let schema = try databasePropertySchema(spec)
                guard !db.properties.contains(where: { $0.name.caseInsensitiveCompare(schema.name) == .orderedSame }) else { throw CLIError.usage("Database property '\(schema.name)' already exists.") }
                db.properties.append(schema)
            }
            let saved = try wsRepo.saveDatabase(db)
            ctx.notifyMutation(entity: "workspace_database"); ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }
        case "db-delete":
            let id = try posUUID(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, label: "database", usage: "aexus workspace db-delete <id>"), db = try requireDB(id, repo: wsRepo)
            try wsRepo.deleteDatabase(id: id); ctx.notifyMutation(entity: "workspace_database"); ctx.emitSuccess(["deletedId": id.uuidString]) { "Deleted database '\(db.title)'." }
        case "db-views", "db-view", "db-view-items": try WorkspaceViewCommands.run(action, args: rest, repository: wsRepo, ctx: ctx)
        case "db-items":
            let dbId = try posUUID(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, label: "database", usage: "aexus workspace db-items <dbId>"), db = try requireDB(dbId, repo: wsRepo)
            let colNames = Dictionary(uniqueKeysWithValues: db.columns.map { ($0.id, $0.name) }), items = try wsRepo.fetchItems(databaseId: dbId)
            ctx.emitSuccess(items) {
                items.isEmpty ? "No items in '\(db.title)'." : items.map { item in
                    let props = db.properties.compactMap { s in item.propertyValues[s.id].map { "\t\(s.name):\($0.displayText(schema: s))" } }.joined()
                    let due = item.dueDate.map { "\tdue:\(item.hasTime ? $0.formatted(.iso8601) : $0.formatted(date: .numeric, time: .omitted))" } ?? ""
                    return "\(item.id.uuidString)\t\(item.isCompleted ? "[x]" : "[ ]") \(item.title)\tcol:\(colNames[item.columnId] ?? item.columnId.uuidString)\tpriority:\(item.priority.displayName)\(due)\(props)"
                }.joined(separator: "\n")
            }
        case "db-item-add":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "column", "notes", "priority", "due-date"])
            let dbId = try posUUID(parsed.positionals, label: "database", usage: "aexus workspace db-item-add <dbId> --title <t> [options]. Run 'aexus workspace --help'.")
            guard let title = parsed.values["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CLIError.usage("Missing --title <t>.") }
            let db = try requireDB(dbId, repo: wsRepo), col = try resolveColumn(parsed.values["column"], in: db), due = try parsed.values["due-date"].map(parseDueDate)
            let saved = try wsRepo.saveItem(WorkspaceItem(databaseId: dbId, title: title, notes: parsed.values["notes"] ?? "", columnId: col.id, sortOrder: try wsRepo.fetchItems(databaseId: dbId).count, isCompleted: col.isCompletedStage, completedAt: col.isCompletedStage ? Date() : nil, dueDate: due?.date, hasTime: due?.hasTime ?? false, priority: try parsePriority(parsed.values["priority"])))
            ctx.notifyMutation(entity: "workspace_item"); ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)\tcol:\(col.name)" }
        case "db-item-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "notes", "completed", "priority", "due-date", "flagged", "linked-note"], multiValueOptions: ["property"])
            var item = try requireItem(try posUUID(parsed.positionals, label: "item", usage: "aexus workspace db-item-update <itemId> [options]. Run 'aexus workspace --help'."), repo: wsRepo)
            if let v = parsed.values["title"] { item.title = v }
            if let v = parsed.values["notes"] { item.notes = v }
            if let v = parsed.values["priority"] { item.priority = try parsePriority(v) }
            if let v = parsed.values["due-date"] { (item.dueDate, item.hasTime) = try parseDueDate(v) }
            let completion = try parsed.values["completed"].map { try CLIContext.parseBool($0, flag: "completed") }
            if let v = parsed.values["flagged"] { item.isFlagged = try CLIContext.parseBool(v, flag: "flagged") }
            if let raw = parsed.values["linked-note"] {
                if raw.lowercased() == "none" { item.linkedNoteId = nil } else {
                    let noteId = try CLIContext.parseUUID(raw, label: "note")
                    guard let note = try ctx.noteRepository().fetchNote(id: noteId), !note.isDeleted else { throw CLIError.notFound("Note not found: \(noteId.uuidString)") }
                    item.linkedNoteId = noteId
                }
            }
            let properties = parsed.multiValues["property", default: []]
            if !properties.isEmpty {
                let db = try requireDB(item.databaseId, repo: wsRepo)
                for a in properties {
                    guard let sep = a.firstIndex(of: "=") else { throw CLIError.usage("--property expects name-or-id=value.") }
                    let key = String(a[..<sep]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let matches = db.properties.filter { $0.id == UUID(uuidString: key) || $0.name.caseInsensitiveCompare(key) == .orderedSame }
                    guard matches.count == 1, let schema = matches.first else { throw CLIError.usage("Use the name or UUID of exactly one database property for '\(key)'.") }
                    item.propertyValues[schema.id] = try databasePropertyValue(String(a[a.index(after: sep)...]), schema: schema)
                }
            }
            let saved = try wsRepo.saveItem(item, completion: completion)
            ctx.notifyMutation(entity: "workspace_item"); ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)\tcompleted:\(saved.isCompleted)" }
        case "db-subtask":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(Array(rest.dropFirst()), valueOptions: ["title", "completed"])
            guard let verb = rest.first?.lowercased(), let itemRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus workspace db-subtask add|check|rename|remove <itemId> [subtaskId].") }
            let itemId = try CLIContext.parseUUID(itemRaw, label: "item"), subtaskId = try parsed.positionals.dropFirst().first.map { try CLIContext.parseUUID($0, label: "subtask") }
            let item: WorkspaceItem
            switch (verb, subtaskId, parsed.values["title"]) {
            case ("add", nil, let t?): item = try wsRepo.addSubtask(itemId: itemId, title: t)
            case ("check", let id?, _): item = try wsRepo.updateSubtaskCompletion(itemId: itemId, subtaskId: id, completion: try parsed.values["completed"].map { try CLIContext.parseBool($0, flag: "completed") } ?? true)
            case ("rename", let id?, let t?): item = try wsRepo.updateSubtaskTitle(itemId: itemId, subtaskId: id, title: t)
            case ("remove", let id?, _): item = try wsRepo.deleteSubtask(itemId: itemId, subtaskId: id)
            default: throw CLIError.usage("Specify an item UUID and the required subtask UUID or --title. Run 'aexus workspace --help'.")
            }
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(item) { item.subtasks.map { "\($0.id.uuidString)\t\($0.isCompleted ? "[x]" : "[ ]") \($0.title)" }.joined(separator: "\n") }
        case "db-item-move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["column"])
            let itemId = try posUUID(parsed.positionals, label: "item", usage: "aexus workspace db-item-move <itemId> --column <colIdOrName>")
            guard let colRaw = parsed.values["column"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil) else { throw CLIError.usage("Missing --column <colIdOrName>.") }
            let item = try requireItem(itemId, repo: wsRepo), targetCol = try resolveColumn(colRaw, in: try requireDB(item.databaseId, repo: wsRepo))
            let moved = try wsRepo.moveItemToColumn(itemId: itemId, columnId: targetCol.id)
            ctx.notifyMutation(entity: "workspace_item"); ctx.emitSuccess(moved) { "Moved item \(moved.id.uuidString) -> \(targetCol.name) (completed=\(moved.isCompleted))" }
        case "db-item-delete":
            let itemId = try posUUID(try CLIArgumentParser.parseSubcommandArgs(rest).positionals, label: "item", usage: "aexus workspace db-item-delete <itemId>")
            _ = try requireItem(itemId, repo: wsRepo); try wsRepo.deleteItem(id: itemId); ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(["deletedId": itemId.uuidString]) { "Deleted item \(itemId.uuidString)" }
        default: throw CLIError.usage("Unknown workspace action '\(action)'. Run 'aexus workspace --help'.")
        }
    }

    private static func parseDueDate(_ raw: String) throws -> (date: Date?, hasTime: Bool) {
        if raw.lowercased() == "none" { return (nil, false) }
        let day = DateFormatter(); day.locale = Locale(identifier: "en_US_POSIX"); day.calendar = Calendar(identifier: .gregorian); day.dateFormat = "yyyy-MM-dd"
        if let d = day.date(from: raw), day.string(from: d) == raw { return (d, false) }
        let ts = ISO8601DateFormatter()
        if let d = ts.date(from: raw) { return (d, true) }
        ts.formatOptions.insert(.withFractionalSeconds)
        if let d = ts.date(from: raw) { return (d, true) }
        throw CLIError.usage("--due-date expects YYYY-MM-DD, an ISO 8601 timestamp, or none.")
    }

    private struct PageTemplateSummary: Encodable { let id: String, title: String, kind: String }

    private static func runPageBridge(_ action: String, args: [String], pages: BlockPageRepository, ctx: CLIContext) throws {
        if action == "templates" {
            _ = try CLIArgumentParser.parseSubcommandArgs(args)
            let templates = BlockWorkspaceBridge.starterBlueprints.map { PageTemplateSummary(id: $0.id, title: $0.title, kind: $0.createsStandaloneDatabase ? "database" : "page") }
                + (try pages.fetchTemplatePages().map { PageTemplateSummary(id: $0.id.uuidString, title: $0.displayTitle, kind: "saved-page") })
            ctx.emitSuccess(templates) { templates.map { "\($0.id)\t\($0.title)\t\($0.kind)" }.joined(separator: "\n") }; return
        }
        let values: Set<String> = action == "page-from-note" ? ["parent", "password"] : action == "page-embed-db" ? ["title"] : action == "template-apply" ? ["title", "parent", "page"] : []
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: values)
        guard let rawID = parsed.positionals.first else { throw CLIError.usage("Missing ID. Run 'aexus workspace --help'.") }
        let bridge = BlockWorkspaceBridge(pages: pages), parent = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent page") }
        if action == "template-apply" {
            let target = try parsed.values["page"].map { try CLIContext.parseUUID($0, label: "target page") }
            guard target == nil || parent == nil else { throw CLIError.usage("Choose --parent or --page.") }
            if let bp = BlockWorkspaceBridge.starterBlueprints.first(where: { $0.id == rawID }) {
                switch try bridge.applyTemplate(bp, title: parsed.values["title"], parentPageId: parent, targetPageId: target) {
                case .page(let p): ctx.notifyMutation(entity: "block_page"); if bp.embedsInlineDatabase { ctx.notifyMutation(entity: "workspace_database") }; ctx.emitSuccess(p) { "\(p.id.uuidString)\t\(p.displayTitle)" }
                case .database(let db): ctx.notifyMutation(entity: "workspace_database"); ctx.emitSuccess(db) { "\(db.id.uuidString)\t\(db.title)" }
                }
            } else {
                guard target == nil else { throw CLIError.usage("Saved page templates create a new page. Use --parent to place it.") }
                guard let id = UUID(uuidString: rawID), let tpl = try pages.fetchPage(id: id), tpl.isTemplate, !tpl.isDeleted else { throw CLIError.notFound("Block Page template not found: \(rawID)") }
                let p = try pages.instantiateTemplate(templateId: id, titleOverride: parsed.values["title"], parentPageId: parent)
                ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(p) { "\(p.id.uuidString)\t\(p.displayTitle)" }
            }
            return
        }
        let id = try CLIContext.parseUUID(rawID, label: action == "page-from-note" ? "note" : "block page")
        switch action {
        case "page-to-note":
            let note = try bridge.syncNote(pageId: id, notes: ctx.noteRepository())
            ctx.notifyMutation(entity: "note"); ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(note) { "\(note.id.uuidString)\t\(note.title)" }
        case "page-from-note":
            let repo = try ctx.noteRepository()
            guard var note = try repo.fetchNote(id: id) else { throw CLIError.notFound("Note not found: \(id.uuidString)") }
            if note.isLocked {
                guard let pw = parsed.values["password"] else { throw CLIError.usage("This note is locked. Pass --password to convert it.", code: "note_locked") }
                note = try repo.unlockNote(id: id, password: pw)
            }
            let p = try bridge.importNote(note, parentPageId: parent); ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(p) { "\(p.id.uuidString)\t\(p.displayTitle)" }
        case "page-to-mindmap":
            let map = try bridge.generateMindMap(pageId: id); ctx.notifyMutation(entity: "mindmap"); ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(map) { "\(map.id.uuidString)\t\(map.title)" }
        case "page-embed-db":
            let db = try bridge.embedDatabase(pageId: id, title: parsed.values["title"] ?? "内嵌任务看板"); ctx.notifyMutation(entity: "workspace_database"); ctx.notifyMutation(entity: "block_page"); ctx.emitSuccess(db) { "\(db.id.uuidString)\t\(db.title)" }
        default: break
        }
    }

    private static func pagePropertyKey(_ raw: String) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.hasPrefix("_") else { throw CLIError.usage("Property names cannot be empty or start with '_'.") }
        return key
    }
    private static func databasePropertySchema(_ raw: String) throws -> DatabasePropertySchema {
        let parts = raw.split(separator: ":", maxSplits: 1); guard parts.count == 2 else { throw CLIError.usage("--property expects name:type.") }
        let name = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines), typeAndOpts = parts[1].split(separator: "=", maxSplits: 1)
        let typeName = typeAndOpts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty, let type = PropertyType.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(typeName) == .orderedSame }) else {
            throw CLIError.usage("--property needs a name and a type from \(PropertyType.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        var options: [PropertyOption] = []
        if typeAndOpts.count == 2 {
            guard type == .select || type == .multiSelect else { throw CLIError.usage("Only select and multiSelect properties have choices.") }
            options = typeAndOpts[1].split(separator: ",").compactMap { let l = $0.trimmingCharacters(in: .whitespacesAndNewlines); return l.isEmpty ? nil : PropertyOption(label: l) }
        }
        return DatabasePropertySchema(name: name, type: type, options: options)
    }
    private static func databasePropertyValue(_ raw: String, schema: DatabasePropertySchema) throws -> PropertyValue {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func choiceID(_ label: String) throws -> UUID {
            if let c = schema.options.first(where: { $0.id == UUID(uuidString: label) || $0.label.caseInsensitiveCompare(label) == .orderedSame }) { return c.id }
            throw CLIError.usage("Unknown choice '\(label)' for '\(schema.name)'.")
        }
        switch schema.type {
        case .text: return .text(raw)
        case .url: return .url(value)
        case .number: guard let n = Double(value), n.isFinite else { throw CLIError.usage("'\(schema.name)' expects a number.") }; return .number(n)
        case .checkbox: return .checkbox(try CLIContext.parseBool(value, flag: schema.name))
        case .select: return .select(value.isEmpty ? nil : try choiceID(value))
        case .multiSelect: return .multiSelect(try value.split(separator: ",").map { try choiceID($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        case .date:
            if value.isEmpty { return .date(nil) }
            let fmt = ISO8601DateFormatter()
            guard let d = fmt.date(from: value) ?? fmt.date(from: "\(value)T00:00:00Z") else { throw CLIError.usage("'\(schema.name)' expects an ISO 8601 date.") }
            return .date(d)
        }
    }

    private struct ResolvedCLILink: Encodable {
        let id: String, sourceKind: CrossLinkEntityKind, sourceId: UUID; var sourceSubId: String? = nil
        let sourceTitle: String, targetKind: CrossLinkEntityKind, targetId: UUID; var targetSubId: String? = nil
        let targetTitle: String, relationType: String; var createdAt: Date? = nil
        var row: String { "\(id)\t\(sourceKind.rawValue):\(sourceId) (\(sourceTitle)) -[\(relationType)]-> \(targetKind.rawValue):\(targetId) (\(targetTitle))" }
    }
    struct LinkGraphNode: Encodable { let id: UUID, title: String, folderId: UUID, isPinned: Bool, isLocked: Bool, tags: [String], degree: Int, hop: Int?, x: CGFloat, y: CGFloat, uri: String }
    struct LinkGraphEdge: Encodable { let sourceId: UUID, targetId: UUID, kind: GraphEdgeKind, sharedTags: [String] }
    struct LinkGraphEntity: Encodable { let endpoint: CrossLinkEndpoint, title: String, uri: String }
    struct LinkGraphPayload: Encodable { let layout: String, focusNoteId: UUID?, depth: Int?, nodes: [LinkGraphNode], edges: [LinkGraphEdge], noteLinks: [NoteLink], crossLinks: [EntityCrossLink], entities: [LinkGraphEntity] }

    static func runLink(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: linkHelp, name: "link", ctx: ctx) else { return }
        let noteRepo = try ctx.noteRepository(), clRepo = try ctx.crossLinkRepository()

        switch action {
        case "list":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind", "id", "sub", "entity"])
            let links: [EntityCrossLink], noteLinks: [NoteLink]
            if let scope = try linkScope(parsed.values) {
                let ep = try resolvedMindMapEndpoint(scope, ctx: ctx)
                links = ep.kind == .mindMap ? try clRepo.graphLinks(scopedTo: ep) : try clRepo.links(for: ep.kind, id: ep.entityId, subId: ep.subId)
                noteLinks = ep.kind == .note && ep.subId == nil ? try noteRepo.fetchOutgoingLinks(for: ep.entityId) + noteRepo.fetchBacklinks(for: ep.entityId) : []
            } else { links = try clRepo.fetchAllLinks(); noteLinks = try noteRepo.fetchAllLinks() }
            let legacyPairs = Set(links.compactMap { isNoteTopologyLink($0.sourceEndpoint, $0.targetEndpoint, relation: $0.relationType) ? "\($0.sourceId)->\($0.targetId)" : nil })
            let docLinks = noteLinks.filter { !legacyPairs.contains($0.id) }
            var endpoints = Set(links.flatMap { [$0.sourceEndpoint, $0.targetEndpoint] }); endpoints.formUnion(docLinks.map { CrossLinkEndpoint(kind: .note, id: $0.sourceNoteId) })
            let titles = try clRepo.displayTitles(for: endpoints)
            let resolved = links.map { l in
                ResolvedCLILink(id: l.id.uuidString, sourceKind: l.sourceKind, sourceId: l.sourceId, sourceSubId: l.sourceSubId, sourceTitle: titles[l.sourceEndpoint] ?? l.sourceKind.displayName,
                                targetKind: l.targetKind, targetId: l.targetId, targetSubId: l.targetSubId, targetTitle: titles[l.targetEndpoint] ?? l.targetKind.displayName, relationType: l.relationType, createdAt: l.createdAt)
            } + docLinks.map { resolvedNoteLink($0, sourceTitle: titles[CrossLinkEndpoint(kind: .note, id: $0.sourceNoteId)] ?? "Note") }
            ctx.emitSuccess(resolved) { resolved.isEmpty ? "No links." : resolved.map(\.row).joined(separator: "\n") }
        case "add":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["from", "to", "relation"])
            guard let fromRaw = parsed.values["from"], let toRaw = parsed.values["to"] else {
                throw CLIError.usage("Usage: aexus link add --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...> [--relation <type>]")
            }
            let src = try resolvedMindMapEndpoint(parseEndpoint(fromRaw), ctx: ctx), dst = try resolvedMindMapEndpoint(parseEndpoint(toRaw), ctx: ctx)
            if src == dst { throw CLIError.usage("Cannot create self-link on \(src.kind.rawValue):\(src.entityId.uuidString).") }
            let rel = parsed.values["relation"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if isNoteTopologyLink(src, dst, relation: rel) {
                let changed = try noteRepo.setNoteConnection(from: src.entityId, to: dst.entityId, connected: true)
                guard let link = try noteRepo.fetchOutgoingLinks(for: src.entityId).first(where: { $0.targetNoteId == dst.entityId }) else { throw CLIError.runtime("Could not save the visible note connection.") }
                let out = resolvedNoteLink(link, sourceTitle: (try clRepo.displayTitles(for: [src]))[src] ?? "Note")
                if changed { ctx.notifyMutation(entity: "note") }
                ctx.emitSuccess(out) { out.row }; return
            }
            guard try entityExists(kind: src.kind, id: src.entityId, ctx: ctx) else { throw CLIError.notFound("Source entity not found: \(src.kind.rawValue):\(src.entityId.uuidString)") }
            guard try entityExists(kind: dst.kind, id: dst.entityId, ctx: ctx) else { throw CLIError.notFound("Target entity not found: \(dst.kind.rawValue):\(dst.entityId.uuidString)") }
            let c = try clRepo.link(sourceKind: src.kind, sourceId: src.entityId, sourceSubId: src.subId, targetKind: dst.kind, targetId: dst.entityId, targetSubId: dst.subId, relationType: rel)
            ctx.notifyMutation(entity: "cross_link")
            ctx.emitSuccess(c) { "\(c.id.uuidString)\t\(c.sourceKind.rawValue):\(c.sourceId.uuidString) -[\(c.relationType)]-> \(c.targetKind.rawValue):\(c.targetId.uuidString)" }
        case "remove":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["from", "to", "id"])
            if let idRaw = parsed.positionals.first ?? parsed.values["id"] {
                let pair = idRaw.components(separatedBy: "->")
                if pair.count == 2, let s = UUID(uuidString: pair[0]), let t = UUID(uuidString: pair[1]) {
                    guard try noteRepo.setNoteConnection(from: s, to: t, connected: false) else { throw CLIError.notFound("Note connection not found: \(idRaw)") }
                    ctx.notifyMutation(entity: "note"); ctx.emitSuccess(["removedId": idRaw]) { "Unlinked the notes and kept their readable text." }; return
                }
                let lid = try CLIContext.parseUUID(idRaw, label: "link")
                guard try clRepo.deleteLink(id: lid) > 0 else { throw CLIError.notFound("Cross-link not found: \(lid.uuidString)") }
                ctx.notifyMutation(entity: "cross_link"); ctx.emitSuccess(["removedId": lid.uuidString]) { "Removed cross-link \(lid.uuidString)" }
            } else if let fromRaw = parsed.values["from"], let toRaw = parsed.values["to"] {
                let src = try parseEndpoint(fromRaw), dst = try parseEndpoint(toRaw)
                if isNoteTopologyLink(src, dst, relation: "") {
                    let removed = try noteRepo.setNoteConnection(from: src.entityId, to: dst.entityId, connected: false)
                    let count = (removed ? 1 : 0) + (try clRepo.unlink(sourceKind: .note, sourceId: src.entityId, targetKind: .note, targetId: dst.entityId))
                    if count > 0 { ctx.notifyMutation(entity: removed ? "note" : "cross_link") }
                    ctx.emitSuccess(["removedCount": count]) { count > 0 ? "Unlinked the notes and kept their readable text." : "No note connection to remove." }; return
                }
                if let s = try? resolvedMindMapEndpoint(src, ctx: ctx), let t = try? resolvedMindMapEndpoint(dst, ctx: ctx), let scope = [s, t].first(where: { $0.kind == .mindMap }) {
                    let links = try clRepo.graphLinks(scopedTo: scope).filter { $0.sourceEndpoint == s && $0.targetEndpoint == t }
                    for link in links { try clRepo.deleteLink(id: link.id) }
                    if !links.isEmpty { ctx.notifyMutation(entity: "cross_link") }
                    ctx.emitSuccess(["removedCount": links.count]) { "Removed \(links.count) cross-link(s)." }; return
                }
                let removed = try clRepo.unlink(sourceKind: src.kind, sourceId: src.entityId, sourceSubId: src.subId, targetKind: dst.kind, targetId: dst.entityId, targetSubId: dst.subId)
                ctx.notifyMutation(entity: "cross_link"); ctx.emitSuccess(["removedCount": removed]) { "Removed \(removed) cross-link(s)." }
            } else { throw CLIError.usage("Usage: aexus link remove <linkId> | --from <...> --to <...>") }
        case "graph":
            let p = try makeLinkGraph(args: rest, ctx: ctx, notes: noteRepo, links: clRepo)
            ctx.emitSuccess(p) {
                var lines = ["\(p.layout.capitalized) · \(p.nodes.count) notes · \(p.edges.count) links · \(p.entities.count) linked entities"]
                if let fid = p.focusNoteId, let focus = p.nodes.first(where: { $0.id == fid })?.title, let d = p.depth { lines.append("Focus \(focus) · \(d) hop\(d == 1 ? "" : "s")") }
                lines += p.nodes.map { "  \($0.uri)\t\($0.title)\t\($0.degree) links" }
                if !p.entities.isEmpty { lines.append("Linked entities"); lines += p.entities.map { "  \($0.uri)\t\($0.title)" } }
                lines += p.crossLinks.map { "  \($0.sourceEndpoint.id) -[\($0.relationType)]-> \($0.targetEndpoint.id)" }
                return lines.joined(separator: "\n")
            }
        default: throw CLIError.usage("Unknown link action '\(action)'. Run 'aexus link --help'.")
        }
    }

    private static func isNoteTopologyLink(_ s: CrossLinkEndpoint, _ t: CrossLinkEndpoint, relation: String) -> Bool {
        s.kind == .note && t.kind == .note && s.subId == nil && t.subId == nil && (relation.isEmpty || relation == CrossLinkRelationType.reference.rawValue)
    }
    private static func resolvedNoteLink(_ l: NoteLink, sourceTitle: String) -> ResolvedCLILink {
        .init(id: l.id, sourceKind: .note, sourceId: l.sourceNoteId, sourceTitle: sourceTitle, targetKind: .note, targetId: l.targetNoteId, targetTitle: l.targetTitle, relationType: CrossLinkRelationType.reference.rawValue)
    }
    private static func makeLinkGraph(args: [String], ctx: CLIContext, notes noteRepo: NoteRepository, links crossRepo: CrossLinkRepository) throws -> LinkGraphPayload {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["kind", "id", "sub", "entity", "layout", "focus", "depth", "folder", "search"], boolFlags: ["shared-tags", "no-cross-links"])
        let values = parsed.values
        guard parsed.positionals.isEmpty else { throw CLIError.usage("Use --focus <noteId> to select a graph node.") }
        let requestedScope = try linkScope(values)
        guard values["focus"] == nil || requestedScope == nil else { throw CLIError.usage("Use either --focus or an entity scope.") }
        guard let depth = Int(values["depth"] ?? "1"), (1...3).contains(depth) else { throw CLIError.usage("--depth must be 1, 2 or 3.") }
        let scopedEndpoint: CrossLinkEndpoint?
        if let requestedScope {
            let ep = try resolvedMindMapEndpoint(requestedScope, ctx: ctx)
            if ep.kind != .note, ep.kind != .mindMap, !(try entityExists(kind: ep.kind, id: ep.entityId, ctx: ctx)) { throw CLIError.notFound("Entity not found: \(ep.id)") }
            scopedEndpoint = ep
        } else { scopedEndpoint = nil }
        let focusedNote = try values["focus"].map { try CLIContext.parseUUID($0, label: "focus note") } ?? scopedEndpoint.flatMap { $0.kind == .note ? $0.entityId : nil }
        let folderId = try values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
        let layoutName = values["layout"]?.lowercased() ?? (focusedNote != nil || values["depth"] != nil ? "radial" : "force")
        var layout: any GraphLayoutStrategy
        switch layoutName {
        case "force": layout = ForceDirectedGraphLayout()
        case "radial": layout = RadialLocalGraphLayout()
        case "hierarchy": layout = MindmapPreviewLayout()
        default: throw CLIError.usage("--layout must be force, radial or hierarchy.")
        }
        var notes = try noteRepo.fetchNotesForGraph(), folders = try noteRepo.fetchAllFolders()
        if let focusedNote, !notes.contains(where: { $0.id == focusedNote }) { throw CLIError.notFound("Visible note not found: \(focusedNote.uuidString)") }
        if let folderId, !folders.contains(where: { $0.id == folderId }) { throw CLIError.notFound("Folder not found: \(folderId.uuidString)") }
        let links = try noteRepo.fetchAllLinks(), noCross = parsed.flags.contains("no-cross-links"), rawCrossLinks: [EntityCrossLink]
        if let ep = scopedEndpoint, ep.kind != .note {
            rawCrossLinks = try crossRepo.graphLinks(scopedTo: ep)
            let related = Set(rawCrossLinks.compactMap { $0.counterpart(for: ep.kind, id: ep.entityId).flatMap { $0.kind == .note ? $0.entityId : nil } })
            notes = notes.filter { related.contains($0.id) }
        } else { rawCrossLinks = noCross ? [] : try crossRepo.graphLinks() }
        let local = layout.mode == .radialLocal || focusedNote != nil || values["depth"] != nil
        var (graph, focus) = KnowledgeGraph.build(notes: notes, folders: folders, links: links, includeSharedTagEdges: parsed.flags.contains("shared-tags"))
            .projected(local: local, focusNoteId: focusedNote, depth: depth, folderId: folderId, searchQuery: values["search"] ?? "")
        layout.prepare(graph: &graph, centerNoteId: focus, in: CGSize(width: 960, height: 640))
        _ = layout.step(graph: &graph, iterations: graph.nodes.count > 192 && layout.mode == .forceGraph ? 4 : 24)
        let graphNodes = graph.nodes.map { LinkGraphNode(id: $0.id, title: $0.displayTitle, folderId: $0.folderId, isPinned: $0.isPinned, isLocked: $0.isLocked, tags: $0.tags, degree: $0.degree, hop: $0.hierarchyDepth, x: $0.position.x, y: $0.position.y, uri: AexusEntityURI(kind: .note, entityId: $0.id).urlString) }
        let nodeIds = Set(graph.nodes.map(\.id)), crossesNonNote = scopedEndpoint.map { $0.kind != .note } ?? false
        let noteLinks = links.filter { $0.sourceNoteId != $0.targetNoteId && nodeIds.contains($0.sourceNoteId) && nodeIds.contains($0.targetNoteId) }
        let crossLinks = noCross ? [] : rawCrossLinks.filter { l in
            switch (l.sourceKind == .note, l.targetKind == .note) {
            case (true, true): return false; case (true, false): return nodeIds.contains(l.sourceId)
            case (false, true): return nodeIds.contains(l.targetId); case (false, false): return crossesNonNote
            }
        }
        var endpoints = Set(crossLinks.flatMap { [$0.sourceEndpoint, $0.targetEndpoint].filter { $0.kind != .note } })
        if let scopedEndpoint, scopedEndpoint.kind != .note, !noCross { endpoints.insert(scopedEndpoint) }
        let titles = try crossRepo.displayTitles(for: endpoints)
        let entities = endpoints.sorted { $0.id < $1.id }.map { LinkGraphEntity(endpoint: $0, title: titles[$0] ?? $0.kind.displayName, uri: AexusEntityURI(kind: $0.kind, entityId: $0.entityId, subId: $0.subId).urlString) }
        return LinkGraphPayload(layout: layoutName, focusNoteId: local ? focus : nil, depth: local ? depth : nil, nodes: graphNodes, edges: graph.edges.map { .init(sourceId: $0.sourceId, targetId: $0.targetId, kind: $0.kind, sharedTags: $0.sharedTags) }, noteLinks: noteLinks, crossLinks: crossLinks, entities: entities)
    }

    private static func resolveColumn(_ raw: String?, in db: WorkspaceDatabase) throws -> KanbanColumn {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            if let def = db.defaultNewItemColumn { return def }; throw CLIError.notFound("Database '\(db.title)' has no columns.")
        }
        if let uuid = UUID(uuidString: raw), let col = db.columns.first(where: { $0.id == uuid }) { return col }
        if let byName = db.columns.first(where: { $0.name.caseInsensitiveCompare(raw) == .orderedSame }) { return byName }
        throw CLIError.notFound("Column '\(raw)' not found in database '\(db.title)'.")
    }
    private static func parsePriority(_ raw: String?) throws -> TaskPriority {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return .none }
        guard let p: TaskPriority = ["none": .none, "0": .none, "low": .low, "1": .low, "medium": .medium, "med": .medium, "2": .medium, "high": .high, "3": .high][raw] else {
            throw CLIError.usage("Invalid --priority '\(raw)'. Expected: none, low, medium, high.")
        }
        return p
    }
    private static func parseEndpoint(_ raw: String) throws -> CrossLinkEndpoint {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("aexus://") {
            guard let uri = AexusEntityURI.parse(trimmed) else { throw CLIError.usage("Invalid aexus:// URI '\(raw)'.") }; return uri.endpoint
        }
        let parts = trimmed.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count >= 2, let kind = CrossLinkEntityKind.parse(parts[0]), let uuid = UUID(uuidString: parts[1]) else {
            throw CLIError.usage("Invalid endpoint '\(raw)'. Expected '<kind>:<uuid>' or 'aexus://<kind>/<uuid>'.")
        }
        return CrossLinkEndpoint(kind: kind, id: uuid, subId: parts.count == 3 ? parts[2] : nil)
    }
    private static func linkScope(_ values: [String: String]) throws -> CrossLinkEndpoint? {
        if let entity = values["entity"] {
            guard values["kind"] == nil, values["id"] == nil, values["sub"] == nil else { throw CLIError.usage("Use --entity or --kind/--id/--sub.") }
            return try parseEndpoint(entity)
        }
        if values["kind"] == nil, values["id"] == nil, values["sub"] == nil { return nil }
        guard let rawKind = values["kind"], let rawId = values["id"] else { throw CLIError.usage("Use --kind and --id together.") }
        guard let kind = CrossLinkEntityKind.parse(rawKind) else { throw CLIError.usage("Invalid --kind '\(rawKind)'.") }
        return CrossLinkEndpoint(kind: kind, id: try CLIContext.parseUUID(rawId, label: "entity"), subId: values["sub"])
    }
    private static func resolvedMindMapEndpoint(_ ep: CrossLinkEndpoint, ctx: CLIContext) throws -> CrossLinkEndpoint {
        guard ep.kind == .mindMap || ep.kind == .mindMapNode else { return ep }
        guard let target = try ctx.mindMapRepository().resolveLinkTarget(ep) else {
            if let topic = ep.subId ?? (ep.kind == .mindMapNode ? ep.entityId.uuidString : nil) { throw CLIError.notFound("Mind map topic not found or not unique: \(topic).") }
            throw CLIError.notFound("Mind map not found: \(ep.entityId).")
        }
        return CrossLinkEndpoint(kind: .mindMap, id: target.document.id, subId: target.topic?.id.uuidString)
    }
    private static func entityExists(kind: CrossLinkEntityKind, id: UUID, ctx: CLIContext) throws -> Bool {
        switch kind {
        case .note: return try ctx.noteRepository().fetchNote(id: id) != nil
        case .mindMap, .mindMapNode: return try ctx.mindMapRepository().fetchDocument(id: id) != nil
        case .drawioDiagram: return try ctx.drawioRepository().fetchDiagram(id: id) != nil
        case .blockPage: return try ctx.blockPageRepository().fetchPage(id: id) != nil
        case .workspaceDatabase: return try ctx.workspaceRepository().fetchDatabase(id: id) != nil
        case .workspaceItem: return try ctx.workspaceRepository().fetchItem(id: id) != nil
        }
    }
}
