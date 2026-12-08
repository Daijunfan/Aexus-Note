import Foundation
import AexusCore

enum CoreCommands {
    static let statusHelp = "USAGE:\n  aexus status\n\nShows active database path, attachments directory, SQLite Schema version,\nWAL journal mode, PRAGMA data_version, and entity counts across all studios."
    static let doctorHelp = "USAGE:\n  aexus doctor [--prune-links]\n\nRuns PRAGMA integrity_check, checks WAL mode & schema version, verifies\nattachment files on disk, and detects broken or legacy unsupported cross-links."
    static let folderHelp = """
    USAGE:
      aexus folder <action> [options]

    ACTIONS:
      list                              List all folders
      create <name> [--parent <id>] [--icon <sf>] [--color <#hex>]
      rename <id> <newName>             Rename a folder
      move <id> [--parent <id|root>]    Move folder to new parent or root
      delete <id>                       Delete a non-default folder (soft-deletes its notes)
      sort <id> [manual|dateEdited|dateCreated|title|inherit]
                                        Override the folder's sort field only
                                        Direction follows settings sortDirection except in manual order
    """
    static let tagHelp = "USAGE:\n  aexus tag <action> [options]\n\nACTIONS:\n  list [--query <text>]             Find active tags and their note counts\n  notes <tag> [<tag>…]              List active notes matching every given tag\n  rename <oldTag> <newTag>          Rename tag across all unlocked notes\n  delete <tag>                      Remove tag from all unlocked notes"
    static let searchHelp = "USAGE:\n  aexus search <query> [--scope all|notes|attachments|workspace|mindmap|drawio] [--folder <id>] [--limit <N>]\n\nSearch note text, attachment filenames and OCR, Workspace, MindMap, and Aexus Pad.\nAttachment results include the source note and, when available, the document segment ID."
    static let backupHelp = "USAGE:\n  aexus backup <action> [options]\n\nACTIONS:\n  create <destPath>                 Export a full .aexusbackup bundle\n  restore <bundlePath>              Restore a .aexusbackup bundle into the target DB\n  inspect <bundlePath>              Inspect manifest summary of a .aexusbackup bundle"
    static let guiHelp = "USAGE:\n  aexus gui <action> [options]\n\nACTIONS:\n  open [target]                     Open Aexus-Note.app or deep-link (note:<id>, drawio:<id>, new, quick-note, aexus://...)\n  reload [--entity <name>]          Broadcast com.aexus.notes.databaseDidMutate live reload signal\n  focus                             Bring /Applications/Aexus-Note.app to foreground"

    private static func resolveAction(_ args: [String], help: String, name: String, ctx: CLIContext) throws -> (String, [String])? {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(help); return nil }
            throw CLIError.usage("Missing \(name) action. Run 'aexus \(name) --help'.")
        }
        if ctx.parsed.help { print(help); return nil }
        return (action, Array(args.dropFirst()))
    }

    struct StatusPayload: Encodable {
        let databasePath: String, attachmentsPath: String, schemaVersion: Int, journalMode: String, dataVersion: Int, counts: [String: Int]
    }

    static func runStatus(args: [String], ctx: CLIContext) throws {
        _ = try CLIArgumentParser.parseSubcommandArgs(args)
        let db = try ctx.openDatabase(), noteRepo = try ctx.noteRepository(), wsRepo = try ctx.workspaceRepository()
        let counts: [String: Int] = [
            "notes": try noteRepo.fetchNoteSummaries(includeDeleted: false).count,
            "deletedNotes": try noteRepo.fetchRecentlyDeletedNoteSummaries().count,
            "folders": try noteRepo.fetchAllFolders().count, "tags": try noteRepo.fetchAllTags().count,
            "attachments": try noteRepo.fetchAllAttachments().count, "noteLinks": try noteRepo.fetchAllLinks().count,
            "blockPages": try ctx.blockPageRepository().fetchPageSummaries(includeDeleted: false, includeTemplates: false, includeSyncedSources: false).count,
            "workspaceDatabases": try wsRepo.fetchDatabases().count, "workspaceItems": try wsRepo.fetchAllItems().count,
            "mindMaps": try ctx.mindMapRepository().fetchDocumentSummaries().count,
            "drawioDiagrams": try ctx.drawioRepository().fetchDiagramSummaries().count,
            "crossLinks": try ctx.crossLinkRepository().fetchAllLinks().count
        ]
        let payload = StatusPayload(databasePath: db.databaseURL.path, attachmentsPath: ctx.attachmentStore().attachmentsRootURL.path,
                                    schemaVersion: try db.currentSchemaVersion(), journalMode: try db.currentJournalMode(),
                                    dataVersion: try db.dataVersion(), counts: counts)
        ctx.emitSuccess(payload) {
            (["Database:    \(payload.databasePath)", "Attachments: \(payload.attachmentsPath)",
              "Schema:      v\(payload.schemaVersion) (journal=\(payload.journalMode), data_version=\(payload.dataVersion))", "Counts:"]
                + counts.keys.sorted().map { "  \($0): \(counts[$0] ?? 0)" }).joined(separator: "\n")
        }
    }

    struct DoctorPayload: Encodable {
        let healthy: Bool, integrityCheck: String, schemaVersion: Int, journalMode: String
        let missingAttachments: [String], brokenCrossLinks: [String], prunedCrossLinks: Int
    }

    static func runDoctor(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, boolFlags: ["prune-links"])
        let db = try ctx.openDatabase(), noteRepo = try ctx.noteRepository(), clRepo = try ctx.crossLinkRepository()
        let integrity = try db.integrityCheck(), schemaVersion = try db.currentSchemaVersion(), journalMode = try db.currentJournalMode()
        let missingAttachments = try noteRepo.fetchAllAttachments().compactMap { att -> String? in
            if let url = try? noteRepo.attachmentStore.validatedFileURL(relativePath: att.relativePath),
               FileManager.default.fileExists(atPath: url.path) { return nil }
            return "\(att.id.uuidString):\(att.relativePath)"
        }
        let brokenCrossLinks = try findBrokenCrossLinks(db: db, clRepo: clRepo)
        var prunedCount = 0
        if parsed.flags.contains("prune-links") && !brokenCrossLinks.isEmpty {
            prunedCount = try clRepo.pruneOrphanedLinks(); ctx.notifyMutation(entity: "cross_link")
        }
        let healthy = integrity.lowercased() == "ok" && schemaVersion == DatabaseManager.currentSchemaVersion
            && journalMode.lowercased() == "wal" && missingAttachments.isEmpty
            && (brokenCrossLinks.isEmpty || prunedCount == brokenCrossLinks.count)
        let payload = DoctorPayload(healthy: healthy, integrityCheck: integrity, schemaVersion: schemaVersion, journalMode: journalMode,
                                    missingAttachments: missingAttachments, brokenCrossLinks: brokenCrossLinks, prunedCrossLinks: prunedCount)
        ctx.emitSuccess(payload) {
            var lines = ["Healthy:            \(healthy ? "YES" : "NO")", "integrity_check:    \(integrity)",
                         "schema_version:     v\(schemaVersion)", "journal_mode:       \(journalMode)",
                         "missingAttachments: \(missingAttachments.count)", "brokenCrossLinks:   \(brokenCrossLinks.count)"]
            if prunedCount > 0 { lines.append("prunedCrossLinks:   \(prunedCount)") }
            return lines.joined(separator: "\n")
        }
    }

    private static func findBrokenCrossLinks(db: DatabaseManager, clRepo: CrossLinkRepository) throws -> [String] {
        var broken = try clRepo.fetchUnsupportedKindLinkIDs()
        let links = try clRepo.fetchAllLinks()
        guard !links.isEmpty else { return broken }
        let existingNotes = Set(try NoteRepository(database: db).fetchAllNotes(includeDeleted: true).map(\.id))
        let existingPages = Set(try BlockPageRepository(database: db).fetchAllPages(includeDeleted: true, includeTemplates: true, includeSyncedSources: true).map(\.id))
        let wsRepo = WorkspaceRepository(database: db)
        let existingDBs = Set(try wsRepo.fetchDatabases().map(\.id)), existingItems = Set(try wsRepo.fetchAllItems().map(\.id))
        let mindMaps = try MindMapRepository(database: db).fetchAllDocuments()
        let existingMindMaps = Set(mindMaps.map(\.id)), existingMindMapNodes = Set(mindMaps.flatMap { $0.nodes.map(\.id) })
        let existingDrawios = Set(try DrawioRepository(database: db).fetchAllDiagrams().map(\.id))
        func exists(_ kind: CrossLinkEntityKind, _ id: UUID) -> Bool {
            switch kind {
            case .note: return existingNotes.contains(id)
            case .blockPage: return existingPages.contains(id)
            case .workspaceDatabase: return existingDBs.contains(id)
            case .workspaceItem: return existingItems.contains(id)
            case .mindMap: return existingMindMaps.contains(id)
            case .mindMapNode: return existingMindMapNodes.contains(id) || existingMindMaps.contains(id)
            case .drawioDiagram: return existingDrawios.contains(id)
            }
        }
        broken.append(contentsOf: links.filter { !exists($0.sourceKind, $0.sourceId) || !exists($0.targetKind, $0.targetId) }.map(\.id.uuidString))
        return broken
    }

    static func runFolder(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: folderHelp, name: "folder", ctx: ctx) else { return }
        let repo = try ctx.noteRepository()
        switch action {
        case "list":
            _ = try CLIArgumentParser.parseSubcommandArgs(rest)
            let folders = try repo.fetchAllFolders()
            ctx.emitSuccess(folders) { folders.isEmpty ? "No folders." : folders.map { "\($0.id.uuidString)\t\($0.name)\tparent:\($0.parentId?.uuidString ?? "root")" }.joined(separator: "\n") }
        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["parent", "icon", "color"])
            guard let name = parsed.positionals.first, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus folder create <name> [--parent <id>] [--icon <sf>] [--color <#hex>]")
            }
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent folder") }
            let folder = try repo.createFolder(name: name, parentId: parentId, icon: parsed.values["icon"] ?? "folder", colorHex: parsed.values["color"])
            ctx.notifyMutation(entity: "folder"); ctx.emitSuccess(folder) { "\(folder.id.uuidString)\t\(folder.name)" }
        case "rename":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard parsed.positionals.count >= 2 else { throw CLIError.usage("Usage: aexus folder rename <id> <newName>") }
            let newName = parsed.positionals[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty else { throw CLIError.usage("Folder name cannot be empty.") }
            let id = try CLIContext.parseUUID(parsed.positionals[0], label: "folder")
            guard var folder = try repo.fetchFolder(id: id) else { throw CLIError.notFound("Folder not found: \(id.uuidString)") }
            folder.name = newName; try repo.updateFolder(folder)
            let updated = try repo.fetchFolder(id: id) ?? folder
            ctx.notifyMutation(entity: "folder"); ctx.emitSuccess(updated) { "\(updated.id.uuidString)\t\(updated.name)" }
        case "sort":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard (1...2).contains(parsed.positionals.count), let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus folder sort <id> [manual|dateEdited|dateCreated|title|inherit]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            guard var folder = try repo.fetchFolder(id: id) else { throw CLIError.notFound("Folder not found: \(id.uuidString)") }
            if parsed.positionals.count == 2 {
                let raw = parsed.positionals[1]
                if raw.lowercased() == "inherit" { folder.sortPreference = nil }
                else if let opt = NoteSortOption.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame }) { folder.sortPreference = opt }
                else { throw CLIError.usage("Choose manual, dateEdited, dateCreated, title, or inherit.") }
                try repo.updateFolder(folder); ctx.notifyMutation(entity: "folder")
            }
            ctx.emitSuccess(folder) { "\(folder.name)\t\(folder.sortPreference?.rawValue ?? "inherit")" }
        case "move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["parent"])
            guard let idRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus folder move <id> [--parent <newParentId|root>]") }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            let rawParent = parsed.values["parent"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil)
            let newParentId = try rawParent.flatMap { ["root", "none"].contains($0.lowercased()) ? nil : try CLIContext.parseUUID($0, label: "parent folder") }
            try repo.moveFolder(id: id, newParentId: newParentId); ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(try repo.fetchFolder(id: id)) { "Moved folder \(id.uuidString) -> \(newParentId?.uuidString ?? "root")" }
        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard let idRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus folder delete <id>") }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            try repo.deleteFolder(id: id); ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(["deletedId": id.uuidString]) { "Deleted folder \(id.uuidString)" }
        default: throw CLIError.usage("Unknown folder action '\(action)'.")
        }
    }

    struct TagEntry: Encodable { let tag: String, count: Int }

    static func runTag(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: tagHelp, name: "tag", ctx: ctx) else { return }
        let repo = try ctx.noteRepository()
        switch action {
        case "list":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["query"])
            let query = parsed.values["query"]?.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)) ?? ""
            let tags = try repo.fetchAllTags().filter { query.isEmpty || $0.tag.localizedCaseInsensitiveContains(query) }.map { TagEntry(tag: $0.tag, count: $0.count) }
            ctx.emitSuccess(tags) { tags.isEmpty ? "No tags." : tags.map { "#\($0.tag)\t(\($0.count))" }.joined(separator: "\n") }
        case "notes":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard !parsed.positionals.isEmpty else { throw CLIError.usage("Usage: aexus tag notes <tag> [<tag>…]") }
            let notes = try SmartFolderEvaluator.evaluate(SmartFolder(name: "", rules: parsed.positionals.map(SmartFolderRule.tag)), notes: repo.fetchAllNotes(), attachments: [])
            ctx.emitSuccess(notes) { notes.map { "\($0.id)\t\($0.title)" }.joined(separator: "\n") }
        case "rename":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard parsed.positionals.count >= 2 else { throw CLIError.usage("Usage: aexus tag rename <oldTag> <newTag>") }
            let updated = try repo.renameTag(from: parsed.positionals[0], to: parsed.positionals[1])
            ctx.notifyMutation(entity: "tag"); ctx.emitSuccess(["updatedNotes": updated]) { "Renamed tag in \(updated) note(s)." }
        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard let target = parsed.positionals.first else { throw CLIError.usage("Usage: aexus tag delete <tag>") }
            let updated = try repo.deleteTag(target)
            ctx.notifyMutation(entity: "tag"); ctx.emitSuccess(["updatedNotes": updated]) { "Removed tag from \(updated) note(s)." }
        default: throw CLIError.usage("Unknown tag action '\(action)'.")
        }
    }

    struct SearchHit: Encodable {
        let scope: String, id: String, title: String, snippet: String, uri: String
        var attachmentId: UUID? = nil, noteId: UUID? = nil, paragraphId: UUID? = nil, segmentId: UUID? = nil
        var canvasId: UUID? = nil, pageId: String? = nil, cellId: String? = nil, topicId: UUID? = nil, location: String? = nil
    }

    static func runSearch(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["scope", "folder", "limit"])
        guard let query = parsed.positionals.first, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError.usage("Usage: aexus search <query> [--scope all|notes|attachments|workspace|mindmap|drawio] [--folder <id>] [--limit <N>]")
        }
        let scope = (parsed.values["scope"] ?? "all").lowercased()
        guard Set(["all", "notes", "attachments", "workspace", "mindmap", "drawio"]).contains(scope) else {
            throw CLIError.usage("Invalid --scope '\(scope)'. Expected: all, notes, attachments, workspace, mindmap, drawio.")
        }
        let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
        let limit = parsed.values["limit"].flatMap(Int.init) ?? 50
        let db = try ctx.openDatabase(), qLower = query.lowercased(), canvasQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var hits: [SearchHit] = []

        if ["all", "notes", "attachments"].contains(scope) {
            let noteRepo = try ctx.noteRepository(), engine = SearchEngine(repository: noteRepo, database: db)
            let results = scope == "attachments" ? [] : try engine.search(query: query, folderId: folderId, limit: limit)
            let attachments = scope == "notes" ? [] : try engine.searchAttachments(query: query, folderId: folderId, limit: limit)
            let attOnly = try engine.attachmentOnlyNoteIds(query: query, notes: results, attachments: attachments)
            for res in results where !attOnly.contains(res.id) {
                let pid = res.note.document.paragraphId(matchingSearchSnippet: res.highlightedSnippet, terms: res.matchedTerms)
                hits.append(SearchHit(scope: "note", id: res.note.id.uuidString, title: res.note.title.isEmpty ? "Untitled" : res.note.title,
                                      snippet: res.highlightedSnippet, uri: AexusEntityURI(kind: .note, entityId: res.note.id, subId: pid?.uuidString, title: res.note.title).urlString, paragraphId: pid))
            }
            let attHits = attachments.prefix(max(0, limit - hits.count))
            let owners = Dictionary(uniqueKeysWithValues: try noteRepo.fetchNotes(ids: attHits.map(\.attachment.noteId), includeDeleted: false).map { ($0.id, $0) })
            for res in attHits {
                let f = res.attachment, sid = owners[f.noteId]?.document.segmentId(forAttachment: f.id)
                hits.append(SearchHit(scope: "attachment", id: f.id.uuidString, title: f.filename, snippet: res.highlightedSnippet,
                                      uri: AexusEntityURI(kind: .note, entityId: f.noteId, subId: sid?.uuidString, title: res.noteTitle).urlString,
                                      attachmentId: f.id, noteId: f.noteId, segmentId: sid))
            }
        }
        if scope == "all" || scope == "workspace" {
            let pages = try ctx.blockPageRepository().fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
            let titlesById = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0.displayTitle) }), terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            var foldersById: [UUID: String]?
            for page in pages where hits.count < limit {
                let matches = page.searchMatches(terms: terms, limit: limit - hits.count)
                guard !matches.isEmpty else { continue }
                if page.folderId != nil, foldersById == nil {
                    foldersById = Dictionary(uniqueKeysWithValues: try ctx.noteRepository().fetchAllFolders().map { ($0.id, $0.name) })
                }
                let parentTitle = page.parentPageId.flatMap { titlesById[$0] } ?? page.folderId.flatMap { foldersById?[$0] }
                for match in matches {
                    let bid = match.blockId?.uuidString, path = [parentTitle, match.location].compactMap { $0 }.joined(separator: " · ")
                    hits.append(SearchHit(scope: bid == nil ? "blockPage" : "blockPageBlock", id: bid ?? page.id.uuidString, title: page.displayTitle,
                                          snippet: match.snippet, uri: AexusEntityURI(kind: .blockPage, entityId: page.id, subId: bid, title: page.displayTitle).urlString,
                                          pageId: bid == nil ? nil : page.id.uuidString, location: path.isEmpty ? nil : path))
                }
            }
            for item in try ctx.workspaceRepository().fetchAllItems() where item.title.lowercased().contains(qLower) || item.notes.lowercased().contains(qLower) {
                hits.append(SearchHit(scope: "workspaceItem", id: item.id.uuidString, title: item.title, snippet: item.notes,
                                      uri: AexusEntityURI(kind: .workspaceItem, entityId: item.id, title: item.title).urlString))
            }
        }
        func canvasScore(_ title: String, _ detail: String) -> Double? {
            title.localizedCaseInsensitiveContains(canvasQuery) ? 2 : (detail.localizedCaseInsensitiveContains(canvasQuery) ? 1 : nil)
        }
        if scope == "all" || scope == "mindmap" {
            for map in try ctx.mindMapRepository().fetchAllDocuments() {
                if map.title.localizedCaseInsensitiveContains(canvasQuery) {
                    hits.append(SearchHit(scope: "mindmap", id: map.id.uuidString, title: map.title, snippet: "\(map.nodeCount) topics (\(map.structureRaw))",
                                          uri: AexusEntityURI(kind: .mindMap, entityId: map.id, title: map.title).urlString))
                }
                for m in CanvasSearch.topics(in: map, score: canvasScore) {
                    hits.append(SearchHit(scope: "mindmap", id: m.topic.id.uuidString, title: m.topic.displayTitle, snippet: m.snippet,
                                          uri: m.uri(documentID: map.id).urlString, canvasId: map.id, topicId: m.topic.id, location: m.location))
                }
            }
        }
        if scope == "all" || scope == "drawio" {
            let repo = try ctx.drawioRepository(), bindingsByDiagram = Dictionary(grouping: try repo.fetchAllBindings(), by: \.diagramId), readableNotes = try repo.fetchBindingNoteSearchText()
            for d in try repo.fetchAllDiagrams() {
                if d.title.localizedCaseInsensitiveContains(canvasQuery) {
                    hits.append(SearchHit(scope: "drawio", id: d.id.uuidString, title: d.title, snippet: "\(d.nodeCount) nodes, \(d.edgeCount) edges",
                                          uri: AexusEntityURI(kind: .drawioDiagram, entityId: d.id, title: d.title).urlString))
                }
                let boundNotes = CanvasSearch.drawioNoteIDsByPage(bindingsByDiagram[d.id] ?? [])
                for shape in CanvasSearch.drawioShapes(in: d) {
                    let noteID = boundNotes[shape.pageId]?[shape.cellId] ?? shape.noteId, note = noteID.flatMap { readableNotes[$0] }
                    guard let m = shape.match(noteTitle: note?.title, noteSnippet: note?.snippet, score: canvasScore) else { continue }
                    hits.append(SearchHit(scope: "drawio", id: "\(d.id):\(shape.pageId):\(shape.cellId)", title: m.title, snippet: m.snippet,
                                          uri: shape.uri(diagramID: d.id, title: m.title).urlString, noteId: note == nil ? nil : noteID,
                                          canvasId: d.id, pageId: shape.pageId, cellId: shape.cellId, location: "\(shape.pageName) · \(d.title)"))
                }
            }
        }
        if hits.count > limit { hits = Array(hits.prefix(limit)) }
        ctx.emitSuccess(hits) {
            hits.isEmpty ? "No matches for '\(query)'."
                : hits.map { "[\($0.scope)] \($0.id)\t\($0.title)\t\($0.location.map { "\($0)\t" } ?? "")\($0.snippet.prefix(80))" }.joined(separator: "\n")
        }
    }

    struct BackupInspectPayload: Encodable { let bundlePath: String, schemaVersion: Int, exportedAt: Date, counts: [String: Int] }

    static func runBackup(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: backupHelp, name: "backup", ctx: ctx) else { return }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"]), manager = BackupManager()
        switch action {
        case "create":
            guard let destRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus backup create <destPath>") }
            let createdURL = try manager.exportBackup(from: ctx.noteRepository(), to: DatabaseManager.resolveEnvironmentPath(destRaw, isDirectory: true))
            ctx.emitSuccess(["bundlePath": createdURL.path]) { "Exported backup to \(createdURL.path)" }
        case "restore":
            guard let srcRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus backup restore <bundlePath>") }
            let srcURL = DatabaseManager.resolveEnvironmentPath(srcRaw, isDirectory: true)
            guard FileManager.default.fileExists(atPath: srcURL.path) else { throw CLIError.notFound("Backup path not found: \(srcURL.path)") }
            guard FileManager.default.fileExists(atPath: srcURL.appendingPathComponent("manifest.json").path) else {
                throw CLIError.usage("Corrupt or invalid backup bundle (missing manifest.json) at \(srcURL.path)")
            }
            try manager.restoreBackup(from: srcURL, into: ctx.noteRepository()); ctx.notifyMutation(entity: "backup_restore")
            ctx.emitSuccess(["restoredFrom": srcURL.path]) { "Restored backup from \(srcURL.path)" }
        case "inspect":
            guard let srcRaw = parsed.positionals.first else { throw CLIError.usage("Usage: aexus backup inspect <bundlePath>") }
            let srcURL = DatabaseManager.resolveEnvironmentPath(srcRaw, isDirectory: true), manifestURL = srcURL.appendingPathComponent("manifest.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw CLIError.notFound("Backup manifest.json not found at \(srcURL.path)") }
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
            let manifest = try decoder.decode(BackupManifest.self, from: Data(contentsOf: manifestURL))
            let counts: [String: Int] = [
                "folders": manifest.folders.count, "notes": manifest.notes.count, "attachments": manifest.attachments.count,
                "versions": manifest.versions.count, "blockPages": manifest.blockPages?.count ?? 0,
                "workspaceDatabases": manifest.workspaceDatabases?.count ?? 0, "workspaceItems": manifest.workspaceItems?.count ?? 0,
                "mindMapDocuments": manifest.mindMapDocuments?.count ?? 0, "drawioDiagrams": manifest.drawioDiagrams?.count ?? 0,
                "entityCrossLinks": manifest.entityCrossLinks?.count ?? 0
            ]
            let payload = BackupInspectPayload(bundlePath: srcURL.path, schemaVersion: manifest.schemaVersion, exportedAt: manifest.exportedAt, counts: counts)
            ctx.emitSuccess(payload) {
                (["Bundle: \(srcURL.path)", "Manifest Schema: v\(manifest.schemaVersion)", "Exported At: \(manifest.exportedAt)"]
                    + counts.keys.sorted().map { "  \($0): \(counts[$0] ?? 0)" }).joined(separator: "\n")
            }
        default: throw CLIError.usage("Unknown backup action '\(action)'.")
        }
    }

    private static func runOpen(_ arguments: [String]) throws -> Int32 {
        let proc = Process(); proc.executableURL = URL(fileURLWithPath: "/usr/bin/open"); proc.arguments = arguments
        try proc.run(); proc.waitUntilExit(); return proc.terminationStatus
    }

    static func runGUI(args: [String], ctx: CLIContext) throws {
        guard let (action, rest) = try resolveAction(args, help: guiHelp, name: "gui", ctx: ctx) else { return }
        switch action {
        case "open":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            let urlToOpen: String?
            if let t = parsed.positionals.first {
                if t.hasPrefix("aexus-notes://") || t.hasPrefix("aexus://") { urlToOpen = t }
                else if t.hasPrefix("note:") { urlToOpen = "aexus-notes://note/\(t.dropFirst(5))" }
                else if t.hasPrefix("drawio:") { urlToOpen = "aexus-notes://drawio/\(t.dropFirst(7))" }
                else if t == "new" || t == "quick-note" { urlToOpen = "aexus-notes://\(t)" }
                else { throw CLIError.usage("Unsupported gui open target '\(t)'.") }
            } else { urlToOpen = nil }
            let status = try runOpen(urlToOpen.map { [$0] } ?? ["-a", "/Applications/Aexus-Note.app"])
            let launched = urlToOpen ?? "/Applications/Aexus-Note.app"
            ctx.emitSuccess(["launched": AnyEncodable(launched), "exitCode": AnyEncodable(Int(status))]) { "Opened \(launched)" }
        case "reload":
            let entity = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["entity"]).values["entity"] ?? "manual_reload"
            ctx.notifyMutation(entity: entity)
            ctx.emitSuccess(["notified": AnyEncodable(true), "dbPath": AnyEncodable(ctx.databaseURL.path), "entity": AnyEncodable(entity)]) {
                "Posted com.aexus.notes.databaseDidMutate (entity=\(entity))"
            }
        case "focus":
            _ = try runOpen(["-a", "/Applications/Aexus Notes.app"])
            ctx.emitSuccess(["focused": "/Applications/Aexus-Note.app"]) { "Focused /Applications/Aexus-Note.app" }
        default: throw CLIError.usage("Unknown gui action '\(action)'.")
        }
    }
}
