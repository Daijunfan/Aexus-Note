import Foundation
import AexusCore
import AexusGraph

enum WorkspaceAndLinkCommands {
    static let workspaceHelp = """
    USAGE:
      aexus workspace <action> [options]

    BLOCK PAGES:
      pages [--tree] [--deleted]
      page-get <id> [--format md|json|text]
      page-create --title <t> [--body <md>] [--file <path|->] [--parent <id>] [--favorite]
      page-update <id> [--title <t>] [--body <md>] [--append <md>] [--favorite <true|false>]
                       [--full-width <true|false>] [--small-text <true|false>] [--font default|serif|mono]
                       [--cover <preset|none>] [--icon <symbol|emoji>] [--description <text>]
                       [--property <key=value>]... [--remove-property <key>]...
                       Cover presets: \(BlockPageCoverPreset.allCases.map(\.rawValue).joined(separator: ", ")).
      page-delete <id> [--permanent]
      page-duplicate <id>                         Duplicate a Notion page and all its Notes and Notion descendants
      page-to-note <pageId>                        Create or synchronize its linked Notes document
      page-from-note <noteId> [--parent <pageId>] [--password <pw>]
      page-to-mindmap <pageId>                     Compile and embed a linked MindMap
      page-embed-db <pageId> [--title <title>]     Create and embed a structured database
      page-embed-study <pageId> <excerptId>       Embed a Study excerpt with its source link
      templates                                   List built-in and saved Notion templates
      template-apply <templateId> [--title <t>] [--parent <pageId> | --page <pageId>]

    DATABASES & ITEMS:
      db-list
      db-create --title <t> [--view list|board|table|calendar|gallery] [--columns <a,b,c>]
      db-update <id> [--title <t>] [--view list|board|table|calendar|gallery] [--property <name:type>]...
        For select and multiSelect properties, add choices as 'Status:select=Draft,Ready'.
      db-delete <id>                            Delete the database and its items
      db-views <dbId>
      db-view <dbId> [--view <name|type|id>] [--file <path|->]
        Omitted view uses the active tab; JSON edits accept filterGroup, sortRules, groupBy, and showCompleted.
      db-view-items <dbId> [--view <name|type|id>]
      db-items <dbId>
      db-item-add <dbId> --title <t> [--column <colIdOrName>] [--notes <n>] [--priority none|low|medium|high]
                           [--due-date <YYYY-MM-DD|ISO-8601>]
      db-item-update <itemId> [--title <t>] [--notes <n>] [--completed <true|false>] [--priority none|low|medium|high]
                              [--property <name-or-id=value>]... [--due-date <YYYY-MM-DD|ISO-8601|none>]
                              [--flagged <true|false>] [--linked-note <noteId|none>]
      db-item-move <itemId> --column <colIdOrName>
      db-item-delete <itemId>
      db-subtask add <itemId> --title <t>
      db-subtask check <itemId> <subtaskId> [--completed <true|false>]
      db-subtask rename <itemId> <subtaskId> --title <t>
      db-subtask remove <itemId> <subtaskId>

    Save a view with a partial JSON file. Omitted keys retain their existing values.
      aexus workspace db-view <dbId> --view table --file ./view.json
      {"filterGroup":{"rules":[{"field":"title","op":"contains","value":"Release"}]},
       "sortRules":[{"field":"dueDate","ascending":true}],"groupBy":{"field":"status"}}
    """

    static let linkHelp = """
    USAGE:
      aexus link <action> [options]

    ACTIONS:
      list [--kind <kind> --id <uuid> [--sub <anchor>] | --entity <aexus://...>]
      add --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...> [--relation <type>]
      remove [--id] <linkId|sourceUUID->targetUUID> | --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...>
      graph [--layout force|radial|hierarchy] [--focus <noteId> --depth 1|2|3]
            [--folder <folderId>] [--search <title|tag|folder>] [--shared-tags] [--no-cross-links]
      graph --kind <kind> --id <uuid> [--sub <anchor>] [same graph options]
      graph --entity <aexus://...> [same graph options]

    A mind-map topic can be scoped with --kind mindMapNode --id <topic UUID> or
    with --kind mindMap --id <map UUID> --sub <topic UUID>.

    Whole-note references appear in the graph and the source note. Removing one by endpoint
    or by its sourceUUID->targetUUID ID unlinks the note and keeps readable text in the body.
    Removing a cross-link by UUID deletes that exact stored record.
    """

    // MARK: - Workspace

    static func runWorkspace(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(workspaceHelp); return }
            throw CLIError.usage("Missing workspace action. Run 'aexus workspace --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(workspaceHelp); return }

        let bpRepo = try ctx.blockPageRepository()
        let wsRepo = try ctx.workspaceRepository()

        switch action {
        case "pages":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["tree", "deleted"])
            let showDeleted = parsed.flags.contains("deleted")
            let pages = showDeleted
                ? try bpRepo.fetchDeletedPages()
                : try bpRepo.fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
            if parsed.flags.contains("tree") && !showDeleted {
                let tree = BlockPageRepository.buildPageTree(from: pages)
                ctx.emitSuccess(pages) {
                    if tree.isEmpty { return "No block pages." }
                    var out: [String] = []
                    func walk(_ node: BlockPageTreeNode, depth: Int) {
                        let pad = String(repeating: "  ", count: depth)
                        out.append("\(pad)- \(node.page.id.uuidString)\t\(node.page.displayTitle)")
                        for c in node.children { walk(c, depth: depth + 1) }
                    }
                    for root in tree { walk(root, depth: 0) }
                    return out.joined(separator: "\n")
                }
            } else {
                ctx.emitSuccess(pages) {
                    if pages.isEmpty { return "No block pages." }
                    return pages.map { p in
                        let fav = p.isFavorite ? " ★" : ""
                        let parent = p.parentPageId?.uuidString ?? "root"
                        return "\(p.id.uuidString)\t\(p.displayTitle)\(fav)\tparent:\(parent)"
                    }.joined(separator: "\n")
                }
            }

        case "page-get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["format"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace page-get <id> [--format md|json|text]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "block page")
            guard let page = try bpRepo.fetchPage(id: id) else {
                throw CLIError.notFound("Block page not found: \(id.uuidString)")
            }
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "text").lowercased()
            switch fmt {
            case "md", "markdown":
                let md = page.toMarkdown()
                ctx.emitRawOrJSON(raw: md, jsonPayload: page)
            case "json":
                try ctx.emitJSONRepresentation(page)
            case "text", "txt":
                ctx.emitSuccess(page) {
                    "ID:    \(page.id.uuidString)\nTitle: \(page.displayTitle)\n---\n\(page.plainText)"
                }
            default:
                throw CLIError.usage("Unsupported block page format '\(fmt)'. Expected: text, md, json.")
            }

        case "page-create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "body", "file", "parent", "folder"],
                boolFlags: ["favorite"]
            )
            guard let title = parsed.values["title"] ?? parsed.positionals.first,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus workspace page-create --title <t> [--body <md>] [--file <path|->] [--parent <id>] [--favorite]")
            }
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent page") }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            var blocks: [PageBlock] = [.paragraph("")]
            if let filePath = parsed.values["file"] {
                let md = try CLIContext.readTextInput(filePath: filePath)
                blocks = BlockTreeEngine.parseMarkdown(md)
            } else if let body = parsed.values["body"] {
                blocks = BlockTreeEngine.parseMarkdown(body)
            }
            let page = try bpRepo.createPage(
                title: title,
                parentPageId: parentId,
                folderId: folderId,
                isFavorite: parsed.flags.contains("favorite"),
                blocks: blocks
            )
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(page) { "\(page.id.uuidString)\t\(page.displayTitle)" }

        case "page-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "body", "file", "append", "favorite", "full-width", "small-text",
                               "font", "cover", "icon", "description"],
                multiValueOptions: ["property", "remove-property"]
            )
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace page-update <id> [options]. Run 'aexus workspace --help'.")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "block page")
            guard var page = try bpRepo.fetchPage(id: id) else {
                throw CLIError.notFound("Block page not found: \(id.uuidString)")
            }
            if let title = parsed.values["title"] { page.title = title }
            if let fav = parsed.values["favorite"] { page.isFavorite = try CLIContext.parseBool(fav, flag: "favorite") }
            if let width = parsed.values["full-width"] { page.isFullWidth = try CLIContext.parseBool(width, flag: "full-width") }
            if let smallText = parsed.values["small-text"] { page.isSmallText = try CLIContext.parseBool(smallText, flag: "small-text") }
            if let font = parsed.values["font"] {
                guard let style = BlockPageFontStyle(rawValue: font.lowercased()) else {
                    throw CLIError.usage("Invalid --font '\(font)'. Expected default, serif, or mono.")
                }
                page.fontStyle = style
            }
            if let cover = parsed.values["cover"] {
                if cover.lowercased() == "none" {
                    page.coverStyle = nil
                } else if let preset = BlockPageCoverPreset(rawValue: cover.lowercased()) {
                    page.coverStyle = preset.rawValue
                } else {
                    throw CLIError.usage("Invalid --cover '\(cover)'. Run 'aexus workspace --help' for presets.")
                }
            }
            if let icon = parsed.values["icon"] { page.icon = icon.isEmpty ? "doc.richtext" : icon }
            if let description = parsed.values["description"] { page.pageDescription = description }
            for property in parsed.multiValues["property", default: []] {
                guard let separator = property.firstIndex(of: "=") else {
                    throw CLIError.usage("--property expects key=value.")
                }
                let key = try pagePropertyKey(String(property[..<separator]))
                page.properties[key] = String(property[property.index(after: separator)...])
            }
            for property in parsed.multiValues["remove-property", default: []] {
                page.properties.removeValue(forKey: try pagePropertyKey(property))
            }
            if let filePath = parsed.values["file"] {
                page.blocks = BlockTreeEngine.parseMarkdown(try CLIContext.readTextInput(filePath: filePath))
            } else if let body = parsed.values["body"] {
                page.blocks = BlockTreeEngine.parseMarkdown(body)
            } else if let append = parsed.values["append"] {
                page.blocks.append(contentsOf: BlockTreeEngine.parseMarkdown(append))
            }
            let saved = try bpRepo.savePage(page)
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.displayTitle)" }

        case "page-to-note", "page-from-note", "page-to-mindmap", "page-embed-db", "page-embed-study", "templates", "template-apply":
            try runPageBridge(action, args: rest, pages: bpRepo, ctx: ctx)

        case "page-duplicate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let rawID = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace page-duplicate <id>")
            }
            let id = try CLIContext.parseUUID(rawID, label: "block page")
            guard let page = try bpRepo.fetchPage(id: id), !page.isDeleted, !page.isTemplate, !page.isSyncedSource else {
                throw CLIError.notFound("Block page not found: \(id.uuidString)")
            }
            let reference = try PageTreeRepository(notes: ctx.noteRepository()).duplicateSubtree(.init(kind: .notion, id: id))
            guard let copy = try bpRepo.fetchPage(id: reference.id) else {
                throw CLIError.notFound("Block page not found: \(reference.id.uuidString)")
            }
            ctx.notifyMutation(entity: "page_tree")
            ctx.notifyMutation(entity: "workspace_database")
            ctx.emitSuccess(copy) { "\(copy.id.uuidString)\t\(copy.displayTitle)" }

        case "page-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["permanent"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace page-delete <id> [--permanent]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "block page")
            guard try bpRepo.fetchPage(id: id) != nil else {
                throw CLIError.notFound("Block page not found: \(id.uuidString)")
            }
            if parsed.flags.contains("permanent") {
                try bpRepo.permanentlyDeletePage(id: id)
            } else {
                try bpRepo.trashPage(id: id)
            }
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(["deletedId": AnyEncodable(id.uuidString), "permanent": AnyEncodable(parsed.flags.contains("permanent"))]) {
                "Deleted block page \(id.uuidString)"
            }

        case "db-list":
            _ = try CLIArgumentParser.parseSubcommandArgs(rest)
            let dbs = try wsRepo.fetchDatabases()
            ctx.emitSuccess(dbs) {
                if dbs.isEmpty { return "No workspace databases." }
                return dbs.map { db in
                    let cols = db.sortedColumns.map(\.name).joined(separator: ", ")
                    let properties = db.properties.isEmpty ? "" :
                        "\tproperties:[\(db.properties.map { "\($0.name):\($0.type.rawValue)" }.joined(separator: ", "))]"
                    return "\(db.id.uuidString)\t\(db.title)\tview:\(db.defaultViewType.rawValue)\tcols:[\(cols)]\(properties)"
                }.joined(separator: "\n")
            }

        case "db-create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["title", "view", "columns", "folder"])
            guard let title = parsed.values["title"] ?? parsed.positionals.first,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus workspace db-create --title <t> [--view list|board|table|calendar|gallery] [--columns <a,b,c>]")
            }
            let viewType: DatabaseViewType
            if let rawView = parsed.values["view"]?.lowercased() {
                guard let parsedView = DatabaseViewType(rawValue: rawView) else {
                    throw CLIError.usage("Invalid --view '\(rawView)'. Expected: list, board, table, calendar, gallery.")
                }
                viewType = parsedView
            } else {
                viewType = .board
            }
            let columns: [KanbanColumn]
            if let colsRaw = parsed.values["columns"] {
                let names = colsRaw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard !names.isEmpty else {
                    throw CLIError.usage("--columns cannot be empty.")
                }
                columns = names.enumerated().map { idx, name in
                    KanbanColumn(
                        name: name,
                        sortOrder: idx,
                        isCompletedStage: idx == names.count - 1 && (name.lowercased().contains("done") || name.lowercased().contains("complete"))
                    )
                }
            } else {
                columns = WorkspaceDatabase.defaultColumns()
            }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let dbModel = WorkspaceDatabase(
                title: title,
                folderId: folderId,
                columns: columns,
                defaultViewType: viewType
            )
            let saved = try wsRepo.saveDatabase(dbModel)
            ctx.notifyMutation(entity: "workspace_database")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }

        case "db-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest, valueOptions: ["title", "view"], multiValueOptions: ["property"]
            )
            let properties = parsed.multiValues["property", default: []]
            guard let rawId = parsed.positionals.first, !parsed.values.isEmpty || !properties.isEmpty else {
                throw CLIError.usage("Usage: aexus workspace db-update <id> [--title <t>] [--view <type>] [--property <name:type>]...")
            }
            let id = try CLIContext.parseUUID(rawId, label: "database")
            guard var database = try wsRepo.fetchDatabase(id: id) else {
                throw CLIError.notFound("Workspace database not found: \(id.uuidString)")
            }
            if let title = parsed.values["title"] { database.title = title }
            if let rawView = parsed.values["view"] {
                guard let view = DatabaseViewType(rawValue: rawView.lowercased()) else {
                    let options = DatabaseViewType.allCases.map(\.rawValue).joined(separator: ", ")
                    throw CLIError.usage("Invalid --view '\(rawView)'. Expected \(options).")
                }
                database.defaultViewType = view
            }
            for specification in properties {
                let schema = try databasePropertySchema(specification)
                guard !database.properties.contains(where: { $0.name.caseInsensitiveCompare(schema.name) == .orderedSame }) else {
                    throw CLIError.usage("Database property '\(schema.name)' already exists.")
                }
                database.properties.append(schema)
            }
            let saved = try wsRepo.saveDatabase(database)
            ctx.notifyMutation(entity: "workspace_database")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }

        case "db-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let rawId = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-delete <id>")
            }
            let id = try CLIContext.parseUUID(rawId, label: "database")
            guard let database = try wsRepo.fetchDatabase(id: id) else {
                throw CLIError.notFound("Workspace database not found: \(id.uuidString)")
            }
            try wsRepo.deleteDatabase(id: id)
            ctx.notifyMutation(entity: "workspace_database")
            ctx.emitSuccess(["deletedId": id.uuidString]) { "Deleted database '\(database.title)'." }

        case "db-views", "db-view", "db-view-items":
            try WorkspaceViewCommands.run(action, args: rest, repository: wsRepo, ctx: ctx)

        case "db-items":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let dbRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-items <dbId>")
            }
            let dbId = try CLIContext.parseUUID(dbRaw, label: "database")
            guard let db = try wsRepo.fetchDatabase(id: dbId) else {
                throw CLIError.notFound("Workspace database not found: \(dbId.uuidString)")
            }
            let colNames = Dictionary(uniqueKeysWithValues: db.columns.map { ($0.id, $0.name) })
            let items = try wsRepo.fetchItems(databaseId: dbId)
            ctx.emitSuccess(items) {
                if items.isEmpty { return "No items in '\(db.title)'." }
                return items.map { item in
                    let col = colNames[item.columnId] ?? item.columnId.uuidString
                    let done = item.isCompleted ? "[x]" : "[ ]"
                    let properties = db.properties.compactMap { schema in
                        item.propertyValues[schema.id].map { "\t\(schema.name):\($0.displayText(schema: schema))" }
                    }.joined()
                    let due = item.dueDate.map {
                        "\tdue:\(item.hasTime ? $0.formatted(.iso8601) : $0.formatted(date: .numeric, time: .omitted))"
                    } ?? ""
                    return "\(item.id.uuidString)\t\(done) \(item.title)\tcol:\(col)\tpriority:\(item.priority.displayName)\(due)\(properties)"
                }.joined(separator: "\n")
            }

        case "db-item-add":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest, valueOptions: ["title", "column", "notes", "priority", "due-date"]
            )
            guard let dbRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-item-add <dbId> --title <t> [options]. Run 'aexus workspace --help'.")
            }
            guard let title = parsed.values["title"], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Missing --title <t>.")
            }
            let dbId = try CLIContext.parseUUID(dbRaw, label: "database")
            guard let db = try wsRepo.fetchDatabase(id: dbId) else {
                throw CLIError.notFound("Workspace database not found: \(dbId.uuidString)")
            }
            let column = try resolveColumn(parsed.values["column"], in: db)
            let priority = try parsePriority(parsed.values["priority"])
            let due = try parsed.values["due-date"].map(parseDueDate)
            let existingCount = try wsRepo.fetchItems(databaseId: dbId).count
            let item = WorkspaceItem(
                databaseId: dbId,
                title: title,
                notes: parsed.values["notes"] ?? "",
                columnId: column.id,
                sortOrder: existingCount,
                isCompleted: column.isCompletedStage,
                completedAt: column.isCompletedStage ? Date() : nil,
                dueDate: due?.date,
                hasTime: due?.hasTime ?? false,
                priority: priority
            )
            let saved = try wsRepo.saveItem(item)
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)\tcol:\(column.name)" }

        case "db-item-update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest, valueOptions: ["title", "notes", "completed", "priority", "due-date", "flagged", "linked-note"],
                multiValueOptions: ["property"]
            )
            guard let itemRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-item-update <itemId> [options]. Run 'aexus workspace --help'.")
            }
            let itemId = try CLIContext.parseUUID(itemRaw, label: "item")
            guard var item = try wsRepo.fetchItem(id: itemId) else {
                throw CLIError.notFound("Workspace item not found: \(itemId.uuidString)")
            }
            if let title = parsed.values["title"] { item.title = title }
            if let notes = parsed.values["notes"] { item.notes = notes }
            if let prio = parsed.values["priority"] { item.priority = try parsePriority(prio) }
            if let rawDue = parsed.values["due-date"] {
                (item.dueDate, item.hasTime) = try parseDueDate(rawDue)
            }
            let completion = try parsed.values["completed"].map { try CLIContext.parseBool($0, flag: "completed") }
            if let raw = parsed.values["flagged"] {
                item.isFlagged = try CLIContext.parseBool(raw, flag: "flagged")
            }
            if let raw = parsed.values["linked-note"] {
                if raw.lowercased() == "none" {
                    item.linkedNoteId = nil
                } else {
                    let noteId = try CLIContext.parseUUID(raw, label: "note")
                    guard let note = try ctx.noteRepository().fetchNote(id: noteId), !note.isDeleted else {
                        throw CLIError.notFound("Note not found: \(noteId.uuidString)")
                    }
                    item.linkedNoteId = noteId
                }
            }
            let properties = parsed.multiValues["property", default: []]
            if !properties.isEmpty {
                guard let database = try wsRepo.fetchDatabase(id: item.databaseId) else {
                    throw CLIError.notFound("Workspace database not found: \(item.databaseId.uuidString)")
                }
                for assignment in properties {
                    guard let separator = assignment.firstIndex(of: "=") else {
                        throw CLIError.usage("--property expects name-or-id=value.")
                    }
                    let key = String(assignment[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let raw = String(assignment[assignment.index(after: separator)...])
                    let matches = database.properties.filter {
                        $0.id == UUID(uuidString: key) || $0.name.caseInsensitiveCompare(key) == .orderedSame
                    }
                    guard matches.count == 1, let schema = matches.first else {
                        throw CLIError.usage("Use the name or UUID of exactly one database property for '\(key)'.")
                    }
                    item.propertyValues[schema.id] = try databasePropertyValue(raw, schema: schema)
                }
            }
            let saved = try wsRepo.saveItem(item, completion: completion)
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)\tcompleted:\(saved.isCompleted)" }

        case "db-subtask":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                Array(rest.dropFirst()), valueOptions: ["title", "completed"]
            )
            guard let verb = rest.first?.lowercased(), let itemRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-subtask add|check|rename|remove <itemId> [subtaskId].")
            }
            let itemId = try CLIContext.parseUUID(itemRaw, label: "item")
            let subtaskId = try parsed.positionals.dropFirst().first.map { try CLIContext.parseUUID($0, label: "subtask") }
            let item: WorkspaceItem
            switch (verb, subtaskId, parsed.values["title"]) {
            case ("add", nil, let title?):
                item = try wsRepo.addSubtask(itemId: itemId, title: title)
            case ("check", let id?, _):
                let completed = try parsed.values["completed"].map { try CLIContext.parseBool($0, flag: "completed") } ?? true
                item = try wsRepo.updateSubtaskCompletion(itemId: itemId, subtaskId: id, completion: completed)
            case ("rename", let id?, let title?):
                item = try wsRepo.updateSubtaskTitle(itemId: itemId, subtaskId: id, title: title)
            case ("remove", let id?, _):
                item = try wsRepo.deleteSubtask(itemId: itemId, subtaskId: id)
            default:
                throw CLIError.usage("Specify an item UUID and the required subtask UUID or --title. Run 'aexus workspace --help'.")
            }
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(item) {
                item.subtasks.map { "\($0.id.uuidString)\t\($0.isCompleted ? "[x]" : "[ ]") \($0.title)" }.joined(separator: "\n")
            }

        case "db-item-move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["column"])
            guard let itemRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-item-move <itemId> --column <colIdOrName>")
            }
            guard let colRaw = parsed.values["column"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil) else {
                throw CLIError.usage("Missing --column <colIdOrName>.")
            }
            let itemId = try CLIContext.parseUUID(itemRaw, label: "item")
            guard let item = try wsRepo.fetchItem(id: itemId) else {
                throw CLIError.notFound("Workspace item not found: \(itemId.uuidString)")
            }
            guard let db = try wsRepo.fetchDatabase(id: item.databaseId) else {
                throw CLIError.notFound("Workspace database not found: \(item.databaseId.uuidString)")
            }
            let targetCol = try resolveColumn(colRaw, in: db)
            let moved = try wsRepo.moveItemToColumn(itemId: itemId, columnId: targetCol.id)
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(moved) { "Moved item \(moved.id.uuidString) -> \(targetCol.name) (completed=\(moved.isCompleted))" }

        case "db-item-delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let itemRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus workspace db-item-delete <itemId>")
            }
            let itemId = try CLIContext.parseUUID(itemRaw, label: "item")
            guard try wsRepo.fetchItem(id: itemId) != nil else {
                throw CLIError.notFound("Workspace item not found: \(itemId.uuidString)")
            }
            try wsRepo.deleteItem(id: itemId)
            ctx.notifyMutation(entity: "workspace_item")
            ctx.emitSuccess(["deletedId": itemId.uuidString]) { "Deleted item \(itemId.uuidString)" }

        default:
            throw CLIError.usage("Unknown workspace action '\(action)'. Run 'aexus workspace --help'.")
        }
    }

    private static func parseDueDate(_ raw: String) throws -> (date: Date?, hasTime: Bool) {
        if raw.lowercased() == "none" { return (nil, false) }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = Calendar(identifier: .gregorian)
        day.dateFormat = "yyyy-MM-dd"
        if let date = day.date(from: raw), day.string(from: date) == raw {
            return (date, false)
        }
        let timestamp = ISO8601DateFormatter()
        if let date = timestamp.date(from: raw) { return (date, true) }
        timestamp.formatOptions.insert(.withFractionalSeconds)
        if let date = timestamp.date(from: raw) { return (date, true) }
        throw CLIError.usage("--due-date expects YYYY-MM-DD, an ISO 8601 timestamp, or none.")
    }

    private struct PageTemplateSummary: Encodable {
        let id: String
        let title: String
        let kind: String
    }

    private static func runPageBridge(
        _ action: String, args: [String], pages: BlockPageRepository, ctx: CLIContext
    ) throws {
        if action == "templates" {
            _ = try CLIArgumentParser.parseSubcommandArgs(args)
            let builtIn = BlockWorkspaceBridge.starterBlueprints.map {
                PageTemplateSummary(id: $0.id, title: $0.title, kind: $0.createsStandaloneDatabase ? "database" : "page")
            }
            let saved = try pages.fetchTemplatePages().map {
                PageTemplateSummary(id: $0.id.uuidString, title: $0.displayTitle, kind: "saved-page")
            }
            let templates = builtIn + saved
            ctx.emitSuccess(templates) {
                templates.map { "\($0.id)\t\($0.title)\t\($0.kind)" }.joined(separator: "\n")
            }
            return
        }

        let values: Set<String>
        switch action {
        case "page-from-note": values = ["parent", "password"]
        case "page-embed-db": values = ["title"]
        case "template-apply": values = ["title", "parent", "page"]
        default: values = []
        }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: values)
        guard let rawID = parsed.positionals.first else {
            throw CLIError.usage("Missing ID. Run 'aexus workspace --help'.")
        }
        let bridge = BlockWorkspaceBridge(pages: pages)
        let parent = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent page") }
        if action == "template-apply" {
            let target = try parsed.values["page"].map { try CLIContext.parseUUID($0, label: "target page") }
            guard target == nil || parent == nil else { throw CLIError.usage("Choose --parent or --page.") }
            if let blueprint = BlockWorkspaceBridge.starterBlueprints.first(where: { $0.id == rawID }) {
                switch try bridge.applyTemplate(blueprint, title: parsed.values["title"], parentPageId: parent, targetPageId: target) {
                case .page(let page):
                    ctx.notifyMutation(entity: "block_page")
                    if blueprint.embedsInlineDatabase { ctx.notifyMutation(entity: "workspace_database") }
                    ctx.emitSuccess(page) { "\(page.id.uuidString)\t\(page.displayTitle)" }
                case .database(let database):
                    ctx.notifyMutation(entity: "workspace_database")
                    ctx.emitSuccess(database) { "\(database.id.uuidString)\t\(database.title)" }
                }
            } else {
                guard target == nil else { throw CLIError.usage("Saved page templates create a new page. Use --parent to place it.") }
                guard let id = UUID(uuidString: rawID), let template = try pages.fetchPage(id: id),
                      template.isTemplate, !template.isDeleted else {
                    throw CLIError.notFound("Notion template not found: \(rawID)")
                }
                let page = try pages.instantiateTemplate(templateId: id, titleOverride: parsed.values["title"], parentPageId: parent)
                ctx.notifyMutation(entity: "block_page")
                ctx.emitSuccess(page) { "\(page.id.uuidString)\t\(page.displayTitle)" }
            }
            return
        }

        let id = try CLIContext.parseUUID(rawID, label: action == "page-from-note" ? "note" : "block page")
        switch action {
        case "page-to-note":
            let note = try bridge.syncNote(pageId: id, notes: ctx.noteRepository())
            ctx.notifyMutation(entity: "note")
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(note) { "\(note.id.uuidString)\t\(note.title)" }
        case "page-from-note":
            let repository = try ctx.noteRepository()
            guard var note = try repository.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            if note.isLocked {
                guard let password = parsed.values["password"] else {
                    throw CLIError.usage("This note is locked. Pass --password to convert it.", code: "note_locked")
                }
                note = try repository.unlockNote(id: id, password: password)
            }
            let page = try bridge.importNote(note, parentPageId: parent)
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(page) { "\(page.id.uuidString)\t\(page.displayTitle)" }
        case "page-to-mindmap":
            let map = try bridge.generateMindMap(pageId: id)
            ctx.notifyMutation(entity: "mindmap")
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(map) { "\(map.id.uuidString)\t\(map.title)" }
        case "page-embed-db":
            let database = try bridge.embedDatabase(pageId: id, title: parsed.values["title"] ?? "内嵌任务看板")
            ctx.notifyMutation(entity: "workspace_database")
            ctx.notifyMutation(entity: "block_page")
            ctx.emitSuccess(database) { "\(database.id.uuidString)\t\(database.title)" }
        case "page-embed-study":
            guard parsed.positionals.count == 2 else {
                throw CLIError.usage("Usage: aexus workspace page-embed-study <pageId> <excerptId>")
            }
            let excerptId = try CLIContext.parseUUID(parsed.positionals[1], label: "study excerpt")
            guard let block = try bridge.embedStudyExcerpt(pageId: id, excerptId: excerptId) else {
                throw CLIError.notFound("Study excerpt not found: \(excerptId.uuidString)")
            }
            ctx.notifyMutation(entity: "block_page")
            ctx.notifyMutation(entity: "cross_link")
            ctx.emitSuccess(block) { "\(block.id.uuidString)\t\(block.text)" }
        default:
            break
        }
    }

    private static func pagePropertyKey(_ raw: String) throws -> String {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.hasPrefix("_") else {
            throw CLIError.usage("Property names cannot be empty or start with '_'.")
        }
        return key
    }

    private static func databasePropertySchema(_ raw: String) throws -> DatabasePropertySchema {
        let parts = raw.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { throw CLIError.usage("--property expects name:type.") }
        let name = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        let typeAndOptions = parts[1].split(separator: "=", maxSplits: 1)
        let typeName = typeAndOptions.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty,
              let type = PropertyType.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(typeName) == .orderedSame }) else {
            let types = PropertyType.allCases.map(\.rawValue).joined(separator: ", ")
            throw CLIError.usage("--property needs a name and a type from \(types).")
        }
        let options: [PropertyOption]
        if typeAndOptions.count == 2 {
            guard type == .select || type == .multiSelect else {
                throw CLIError.usage("Only select and multiSelect properties have choices.")
            }
            options = typeAndOptions[1].split(separator: ",").compactMap {
                let label = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return label.isEmpty ? nil : PropertyOption(label: label)
            }
        } else {
            options = []
        }
        return DatabasePropertySchema(name: name, type: type, options: options)
    }

    private static func databasePropertyValue(_ raw: String, schema: DatabasePropertySchema) throws -> PropertyValue {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func choiceID(_ label: String) throws -> UUID {
            if let choice = schema.options.first(where: {
                $0.id == UUID(uuidString: label) || $0.label.caseInsensitiveCompare(label) == .orderedSame
            }) {
                return choice.id
            }
            throw CLIError.usage("Unknown choice '\(label)' for '\(schema.name)'.")
        }
        switch schema.type {
        case .text:
            return .text(raw)
        case .url:
            return .url(value)
        case .number:
            if let number = Double(value), number.isFinite { return .number(number) }
            throw CLIError.usage("'\(schema.name)' expects a number.")
        case .checkbox:
            return .checkbox(try CLIContext.parseBool(value, flag: schema.name))
        case .select:
            return .select(value.isEmpty ? nil : try choiceID(value))
        case .multiSelect:
            return .multiSelect(try value.split(separator: ",").map {
                try choiceID($0.trimmingCharacters(in: .whitespacesAndNewlines))
            })
        case .date:
            if value.isEmpty { return .date(nil) }
            let formatter = ISO8601DateFormatter()
            let date = formatter.date(from: value) ?? formatter.date(from: "\(value)T00:00:00Z")
            guard let date else { throw CLIError.usage("'\(schema.name)' expects an ISO 8601 date.") }
            return .date(date)
        }
    }

    // MARK: - Links (`note_links` + `entity_cross_links`)

    private struct ResolvedCLILink: Encodable {
        let id: String
        let sourceKind: CrossLinkEntityKind
        let sourceId: UUID
        var sourceSubId: String? = nil
        let sourceTitle: String
        let targetKind: CrossLinkEntityKind
        let targetId: UUID
        var targetSubId: String? = nil
        let targetTitle: String
        let relationType: String
        var createdAt: Date? = nil

        var row: String {
            "\(id)\t\(sourceKind.rawValue):\(sourceId) (\(sourceTitle)) -[\(relationType)]-> \(targetKind.rawValue):\(targetId) (\(targetTitle))"
        }
    }

    struct LinkGraphNode: Encodable {
        let id: UUID
        let title: String
        let folderId: UUID
        let isPinned: Bool
        let isLocked: Bool
        let tags: [String]
        let degree: Int
        let hop: Int?
        let x: CGFloat
        let y: CGFloat
        let uri: String
    }

    struct LinkGraphEdge: Encodable {
        let sourceId: UUID
        let targetId: UUID
        let kind: GraphEdgeKind
        let sharedTags: [String]
    }

    struct LinkGraphEntity: Encodable {
        let endpoint: CrossLinkEndpoint
        let title: String
        let uri: String
    }

    struct LinkGraphPayload: Encodable {
        let layout: String
        let focusNoteId: UUID?
        let depth: Int?
        let nodes: [LinkGraphNode]
        let edges: [LinkGraphEdge]
        let noteLinks: [NoteLink]
        let crossLinks: [EntityCrossLink]
        let entities: [LinkGraphEntity]
    }

    static func runLink(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(linkHelp); return }
            throw CLIError.usage("Missing link action. Run 'aexus link --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(linkHelp); return }

        let noteRepo = try ctx.noteRepository()
        let clRepo = try ctx.crossLinkRepository()

        switch action {
        case "list":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["kind", "id", "sub", "entity"])
            let links: [EntityCrossLink]
            let noteLinks: [NoteLink]
            if let scope = try linkScope(parsed.values) {
                let endpoint = try resolvedMindMapEndpoint(scope, ctx: ctx)
                links = endpoint.kind == .mindMap
                    ? try clRepo.graphLinks(scopedTo: endpoint)
                    : try clRepo.links(for: endpoint.kind, id: endpoint.entityId, subId: endpoint.subId)
                noteLinks = endpoint.kind == .note && endpoint.subId == nil
                    ? try noteRepo.fetchOutgoingLinks(for: endpoint.entityId) + noteRepo.fetchBacklinks(for: endpoint.entityId) : []
            } else {
                links = try clRepo.fetchAllLinks()
                noteLinks = try noteRepo.fetchAllLinks()
            }
            let legacyPairs = Set(links.compactMap { link in
                isNoteTopologyLink(link.sourceEndpoint, link.targetEndpoint, relation: link.relationType)
                    ? "\(link.sourceId)->\(link.targetId)" : nil
            })
            let documentLinks = noteLinks.filter { !legacyPairs.contains($0.id) }
            var endpoints = Set(links.flatMap { [$0.sourceEndpoint, $0.targetEndpoint] })
            endpoints.formUnion(documentLinks.map { CrossLinkEndpoint(kind: .note, id: $0.sourceNoteId) })
            let titles = try clRepo.displayTitles(for: endpoints)
            let resolved = links.map { link in
                ResolvedCLILink(
                    id: link.id.uuidString, sourceKind: link.sourceKind, sourceId: link.sourceId,
                    sourceSubId: link.sourceSubId, sourceTitle: titles[link.sourceEndpoint] ?? link.sourceKind.displayName,
                    targetKind: link.targetKind, targetId: link.targetId, targetSubId: link.targetSubId,
                    targetTitle: titles[link.targetEndpoint] ?? link.targetKind.displayName,
                    relationType: link.relationType, createdAt: link.createdAt
                )
            } + documentLinks.map { link in
                resolvedNoteLink(link, sourceTitle: titles[CrossLinkEndpoint(kind: .note, id: link.sourceNoteId)] ?? "Note")
            }
            ctx.emitSuccess(resolved) {
                resolved.isEmpty ? "No links." : resolved.map(\.row).joined(separator: "\n")
            }

        case "add":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["from", "to", "relation"])
            guard let fromRaw = parsed.values["from"], let toRaw = parsed.values["to"] else {
                throw CLIError.usage("Usage: aexus link add --from <kind:uuid|aexus://...> --to <kind:uuid|aexus://...> [--relation <type>]")
            }
            let src = try resolvedMindMapEndpoint(parseEndpoint(fromRaw), ctx: ctx)
            let dst = try resolvedMindMapEndpoint(parseEndpoint(toRaw), ctx: ctx)
            if src == dst {
                throw CLIError.usage("Cannot create self-link on \(src.kind.rawValue):\(src.entityId.uuidString).")
            }
            let rel = parsed.values["relation"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if isNoteTopologyLink(src, dst, relation: rel) {
                let changed = try noteRepo.setNoteConnection(from: src.entityId, to: dst.entityId, connected: true)
                guard let link = try noteRepo.fetchOutgoingLinks(for: src.entityId).first(where: { $0.targetNoteId == dst.entityId }) else {
                    throw CLIError.runtime("Could not save the visible note connection.")
                }
                let titles = try clRepo.displayTitles(for: [src])
                let output = resolvedNoteLink(link, sourceTitle: titles[src] ?? "Note")
                if changed { ctx.notifyMutation(entity: "note") }
                ctx.emitSuccess(output) { output.row }
                return
            }
            guard try entityExists(kind: src.kind, id: src.entityId, ctx: ctx) else {
                throw CLIError.notFound("Source entity not found: \(src.kind.rawValue):\(src.entityId.uuidString)")
            }
            guard try entityExists(kind: dst.kind, id: dst.entityId, ctx: ctx) else {
                throw CLIError.notFound("Target entity not found: \(dst.kind.rawValue):\(dst.entityId.uuidString)")
            }
            let created = try clRepo.link(
                sourceKind: src.kind,
                sourceId: src.entityId,
                sourceSubId: src.subId,
                targetKind: dst.kind,
                targetId: dst.entityId,
                targetSubId: dst.subId,
                relationType: rel
            )
            ctx.notifyMutation(entity: "cross_link")
            ctx.emitSuccess(created) {
                "\(created.id.uuidString)\t\(created.sourceKind.rawValue):\(created.sourceId.uuidString) -[\(created.relationType)]-> \(created.targetKind.rawValue):\(created.targetId.uuidString)"
            }

        case "remove":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["from", "to", "id"])
            if let idRaw = parsed.positionals.first ?? parsed.values["id"] {
                let pair = idRaw.components(separatedBy: "->")
                if pair.count == 2, let source = UUID(uuidString: pair[0]), let target = UUID(uuidString: pair[1]) {
                    guard try noteRepo.setNoteConnection(from: source, to: target, connected: false) else {
                        throw CLIError.notFound("Note connection not found: \(idRaw)")
                    }
                    ctx.notifyMutation(entity: "note")
                    ctx.emitSuccess(["removedId": idRaw]) { "Unlinked the notes and kept their readable text." }
                    return
                }
                let lid = try CLIContext.parseUUID(idRaw, label: "link")
                guard try clRepo.deleteLink(id: lid) > 0 else {
                    throw CLIError.notFound("Cross-link not found: \(lid.uuidString)")
                }
                ctx.notifyMutation(entity: "cross_link")
                ctx.emitSuccess(["removedId": lid.uuidString]) { "Removed cross-link \(lid.uuidString)" }
            } else if let fromRaw = parsed.values["from"], let toRaw = parsed.values["to"] {
                let src = try parseEndpoint(fromRaw)
                let dst = try parseEndpoint(toRaw)
                if isNoteTopologyLink(src, dst, relation: "") {
                    let removed = try noteRepo.setNoteConnection(from: src.entityId, to: dst.entityId, connected: false)
                    let removedOtherRelations = try clRepo.unlink(
                        sourceKind: .note, sourceId: src.entityId, targetKind: .note, targetId: dst.entityId
                    )
                    let count = (removed ? 1 : 0) + removedOtherRelations
                    if count > 0 { ctx.notifyMutation(entity: removed ? "note" : "cross_link") }
                    ctx.emitSuccess(["removedCount": count]) {
                        count > 0 ? "Unlinked the notes and kept their readable text." : "No note connection to remove."
                    }
                    return
                }
                if let source = try? resolvedMindMapEndpoint(src, ctx: ctx),
                   let target = try? resolvedMindMapEndpoint(dst, ctx: ctx),
                   let scope = [source, target].first(where: { $0.kind == .mindMap }) {
                    let links = try clRepo.graphLinks(scopedTo: scope).filter {
                        $0.sourceEndpoint == source && $0.targetEndpoint == target
                    }
                    for link in links { try clRepo.deleteLink(id: link.id) }
                    if !links.isEmpty { ctx.notifyMutation(entity: "cross_link") }
                    ctx.emitSuccess(["removedCount": links.count]) { "Removed \(links.count) cross-link(s)." }
                    return
                }
                let removed = try clRepo.unlink(
                    sourceKind: src.kind,
                    sourceId: src.entityId,
                    sourceSubId: src.subId,
                    targetKind: dst.kind,
                    targetId: dst.entityId,
                    targetSubId: dst.subId
                )
                ctx.notifyMutation(entity: "cross_link")
                ctx.emitSuccess(["removedCount": removed]) { "Removed \(removed) cross-link(s)." }
            } else {
                throw CLIError.usage("Usage: aexus link remove <linkId> | --from <...> --to <...>")
            }

        case "graph":
            let payload = try makeLinkGraph(args: rest, ctx: ctx, notes: noteRepo, links: clRepo)
            ctx.emitSuccess(payload) {
                let focus = payload.focusNoteId.flatMap { id in payload.nodes.first(where: { $0.id == id })?.title }
                var lines = ["\(payload.layout.capitalized) · \(payload.nodes.count) notes · \(payload.edges.count) links · \(payload.entities.count) linked entities"]
                if let focus, let depth = payload.depth {
                    lines.append("Focus \(focus) · \(depth) hop\(depth == 1 ? "" : "s")")
                }
                lines += payload.nodes.map { "  \($0.uri)\t\($0.title)\t\($0.degree) links" }
                if !payload.entities.isEmpty {
                    lines.append("Linked entities")
                    lines += payload.entities.map { "  \($0.uri)\t\($0.title)" }
                }
                if !payload.crossLinks.isEmpty {
                    lines += payload.crossLinks.map { "  \($0.sourceEndpoint.id) -[\($0.relationType)]-> \($0.targetEndpoint.id)" }
                }
                return lines.joined(separator: "\n")
            }

        default:
            throw CLIError.usage("Unknown link action '\(action)'. Run 'aexus link --help'.")
        }
    }

    // MARK: - Helpers

    private static func isNoteTopologyLink(_ source: CrossLinkEndpoint, _ target: CrossLinkEndpoint, relation: String) -> Bool {
        source.kind == .note && target.kind == .note && source.subId == nil && target.subId == nil
            && (relation.isEmpty || relation == CrossLinkRelationType.reference.rawValue)
    }

    private static func resolvedNoteLink(_ link: NoteLink, sourceTitle: String) -> ResolvedCLILink {
        ResolvedCLILink(
            id: link.id, sourceKind: .note, sourceId: link.sourceNoteId, sourceTitle: sourceTitle,
            targetKind: .note, targetId: link.targetNoteId, targetTitle: link.targetTitle,
            relationType: CrossLinkRelationType.reference.rawValue
        )
    }

    private static func makeLinkGraph(
        args: [String], ctx: CLIContext, notes noteRepo: NoteRepository, links crossRepo: CrossLinkRepository
    ) throws -> LinkGraphPayload {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(
            args, valueOptions: ["kind", "id", "sub", "entity", "layout", "focus", "depth", "folder", "search"],
            boolFlags: ["shared-tags", "no-cross-links"]
        )
        let values = parsed.values
        guard parsed.positionals.isEmpty else { throw CLIError.usage("Use --focus <noteId> to select a graph node.") }
        let requestedScope = try linkScope(values)
        guard values["focus"] == nil || requestedScope == nil else {
            throw CLIError.usage("Use either --focus or an entity scope.")
        }
        guard let depth = Int(values["depth"] ?? "1"), (1...3).contains(depth) else {
            throw CLIError.usage("--depth must be 1, 2 or 3.")
        }

        let scopedEndpoint: CrossLinkEndpoint?
        if let requestedScope {
            let endpoint = try resolvedMindMapEndpoint(requestedScope, ctx: ctx)
            if endpoint.kind != .note, endpoint.kind != .mindMap,
               !(try entityExists(kind: endpoint.kind, id: endpoint.entityId, ctx: ctx)) {
                throw CLIError.notFound("Entity not found: \(endpoint.id)")
            }
            scopedEndpoint = endpoint
        } else {
            scopedEndpoint = nil
        }
        let focusedNote = try values["focus"].map { try CLIContext.parseUUID($0, label: "focus note") }
            ?? scopedEndpoint.flatMap { $0.kind == .note ? $0.entityId : nil }
        let folderId = try values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
        let layoutName = values["layout"]?.lowercased() ?? (focusedNote != nil || values["depth"] != nil ? "radial" : "force")
        var layout: any GraphLayoutStrategy
        switch layoutName {
        case "force": layout = ForceDirectedGraphLayout()
        case "radial": layout = RadialLocalGraphLayout()
        case "hierarchy": layout = MindmapPreviewLayout()
        default: throw CLIError.usage("--layout must be force, radial or hierarchy.")
        }

        var notes = try noteRepo.fetchNotesForGraph()
        let folders = try noteRepo.fetchAllFolders()
        if let focusedNote, !notes.contains(where: { $0.id == focusedNote }) {
            throw CLIError.notFound("Visible note not found: \(focusedNote.uuidString)")
        }
        if let folderId, !folders.contains(where: { $0.id == folderId }) {
            throw CLIError.notFound("Folder not found: \(folderId.uuidString)")
        }
        let links = try noteRepo.fetchAllLinks()
        let rawCrossLinks: [EntityCrossLink]
        if let endpoint = scopedEndpoint, endpoint.kind != .note {
            rawCrossLinks = try crossRepo.graphLinks(scopedTo: endpoint)
            let relatedNotes = Set(rawCrossLinks.compactMap {
                $0.counterpart(for: endpoint.kind, id: endpoint.entityId).flatMap { $0.kind == .note ? $0.entityId : nil }
            })
            notes = notes.filter { relatedNotes.contains($0.id) }
        } else {
            rawCrossLinks = parsed.flags.contains("no-cross-links") ? [] : try crossRepo.graphLinks()
        }

        let local = layout.mode == .radialLocal || focusedNote != nil || values["depth"] != nil
        var (graph, focus) = KnowledgeGraph.build(
            notes: notes, folders: folders, links: links, includeSharedTagEdges: parsed.flags.contains("shared-tags")
        ).projected(local: local, focusNoteId: focusedNote, depth: depth, folderId: folderId, searchQuery: values["search"] ?? "")
        let size = CGSize(width: 960, height: 640)
        layout.prepare(graph: &graph, centerNoteId: focus, in: size)
        _ = layout.step(graph: &graph, iterations: graph.nodes.count > 192 && layout.mode == .forceGraph ? 4 : 24)

        let graphNodes = graph.nodes.map { node in
            LinkGraphNode(
                id: node.id, title: node.displayTitle, folderId: node.folderId, isPinned: node.isPinned,
                isLocked: node.isLocked, tags: node.tags, degree: node.degree, hop: node.hierarchyDepth,
                x: node.position.x, y: node.position.y,
                uri: AexusEntityURI(kind: .note, entityId: node.id).urlString
            )
        }
        let nodeIds = Set(graph.nodes.map(\.id))
        let noteLinks = links.filter { $0.sourceNoteId != $0.targetNoteId && nodeIds.contains($0.sourceNoteId) && nodeIds.contains($0.targetNoteId) }
        let crossesNonNoteScope = scopedEndpoint.map { $0.kind != .note } ?? false
        let crossLinks = parsed.flags.contains("no-cross-links") ? [] : rawCrossLinks.filter { link in
            switch (link.sourceKind == .note, link.targetKind == .note) {
            case (true, true): return false
            case (true, false): return nodeIds.contains(link.sourceId)
            case (false, true): return nodeIds.contains(link.targetId)
            case (false, false): return crossesNonNoteScope
            }
        }
        var endpoints = Set(crossLinks.flatMap { [$0.sourceEndpoint, $0.targetEndpoint].filter { $0.kind != .note } })
        if let scopedEndpoint, scopedEndpoint.kind != .note, !parsed.flags.contains("no-cross-links") { endpoints.insert(scopedEndpoint) }
        let titles = try crossRepo.displayTitles(for: endpoints)
        let entities = endpoints.sorted { $0.id < $1.id }.map { endpoint in
            LinkGraphEntity(
                endpoint: endpoint, title: titles[endpoint] ?? endpoint.kind.displayName,
                uri: AexusEntityURI(kind: endpoint.kind, entityId: endpoint.entityId, subId: endpoint.subId).urlString
            )
        }
        let edges = graph.edges.map {
            LinkGraphEdge(sourceId: $0.sourceId, targetId: $0.targetId, kind: $0.kind, sharedTags: $0.sharedTags)
        }
        return LinkGraphPayload(
            layout: layoutName, focusNoteId: local ? focus : nil, depth: local ? depth : nil,
            nodes: graphNodes, edges: edges, noteLinks: noteLinks, crossLinks: crossLinks, entities: entities
        )
    }

    private static func resolveColumn(_ raw: String?, in db: WorkspaceDatabase) throws -> KanbanColumn {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            if let def = db.defaultNewItemColumn { return def }
            throw CLIError.notFound("Database '\(db.title)' has no columns.")
        }
        if let uuid = UUID(uuidString: raw), let col = db.columns.first(where: { $0.id == uuid }) {
            return col
        }
        if let byName = db.columns.first(where: { $0.name.caseInsensitiveCompare(raw) == .orderedSame }) {
            return byName
        }
        throw CLIError.notFound("Column '\(raw)' not found in database '\(db.title)'.")
    }

    private static func parsePriority(_ raw: String?) throws -> TaskPriority {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return .none
        }
        switch raw {
        case "none", "0": return .none
        case "low", "1": return .low
        case "medium", "med", "2": return .medium
        case "high", "3": return .high
        default: throw CLIError.usage("Invalid --priority '\(raw)'. Expected: none, low, medium, high.")
        }
    }

    private static func parseEndpoint(_ raw: String) throws -> CrossLinkEndpoint {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("aexus://") {
            guard let uri = AexusEntityURI.parse(trimmed) else {
                throw CLIError.usage("Invalid aexus:// URI '\(raw)'.")
            }
            return uri.endpoint
        }
        let parts = trimmed.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count >= 2,
              let kind = CrossLinkEntityKind.parse(parts[0]),
              let uuid = UUID(uuidString: parts[1]) else {
            throw CLIError.usage("Invalid endpoint '\(raw)'. Expected '<kind>:<uuid>' or 'aexus://<kind>/<uuid>'.")
        }
        let subId = parts.count == 3 ? parts[2] : nil
        return CrossLinkEndpoint(kind: kind, id: uuid, subId: subId)
    }

    private static func linkScope(_ values: [String: String]) throws -> CrossLinkEndpoint? {
        if let entity = values["entity"] {
            guard values["kind"] == nil, values["id"] == nil, values["sub"] == nil else {
                throw CLIError.usage("Use --entity or --kind/--id/--sub.")
            }
            return try parseEndpoint(entity)
        }
        if values["kind"] == nil, values["id"] == nil, values["sub"] == nil { return nil }
        guard let rawKind = values["kind"], let rawId = values["id"] else {
            throw CLIError.usage("Use --kind and --id together.")
        }
        guard let kind = CrossLinkEntityKind.parse(rawKind) else { throw CLIError.usage("Invalid --kind '\(rawKind)'.") }
        return CrossLinkEndpoint(kind: kind, id: try CLIContext.parseUUID(rawId, label: "entity"), subId: values["sub"])
    }

    private static func resolvedMindMapEndpoint(_ endpoint: CrossLinkEndpoint, ctx: CLIContext) throws -> CrossLinkEndpoint {
        guard endpoint.kind == .mindMap || endpoint.kind == .mindMapNode else { return endpoint }
        guard let target = try ctx.mindMapRepository().resolveLinkTarget(endpoint) else {
            let topic = endpoint.subId ?? (endpoint.kind == .mindMapNode ? endpoint.entityId.uuidString : nil)
            if let topic { throw CLIError.notFound("Mind map topic not found or not unique: \(topic).") }
            throw CLIError.notFound("Mind map not found: \(endpoint.entityId).")
        }
        return CrossLinkEndpoint(kind: .mindMap, id: target.document.id, subId: target.topic?.id.uuidString)
    }

    private static func entityExists(kind: CrossLinkEntityKind, id: UUID, ctx: CLIContext) throws -> Bool {
        switch kind {
        case .note:
            return try ctx.noteRepository().fetchNote(id: id) != nil
        case .mindMap, .mindMapNode:
            return try ctx.mindMapRepository().fetchDocument(id: id) != nil
        case .drawioDiagram:
            return try ctx.drawioRepository().fetchDiagram(id: id) != nil
        case .studyDocument:
            return try ctx.studyRepository().fetchDocument(id: id) != nil
        case .studyExcerpt:
            return try ctx.studyRepository().fetchExcerpt(id: id) != nil
        case .studyFlashcard:
            return try ctx.studyRepository().fetchFlashcard(id: id) != nil
        case .blockPage:
            return try ctx.blockPageRepository().fetchPage(id: id) != nil
        case .workspaceDatabase:
            return try ctx.workspaceRepository().fetchDatabase(id: id) != nil
        case .workspaceItem:
            return try ctx.workspaceRepository().fetchItem(id: id) != nil
        }
    }
}
