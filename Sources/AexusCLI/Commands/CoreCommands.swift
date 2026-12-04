import Foundation
import AexusCore

enum CoreCommands {
    static let statusHelp = """
    USAGE:
      aexus status

    Shows active database path, attachments directory, SQLite Schema version,
    WAL journal mode, PRAGMA data_version, and entity counts across all studios.
    """

    static let doctorHelp = """
    USAGE:
      aexus doctor [--prune-links]

    Runs PRAGMA integrity_check, checks WAL mode & schema version, verifies
    attachment files on disk, and detects broken cross-links.
    """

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

    static let tagHelp = """
    USAGE:
      aexus tag <action> [options]

    ACTIONS:
      list [--query <text>]             Find active tags and their note counts
      notes <tag> [<tag>…]              List active notes matching every given tag
      rename <oldTag> <newTag>          Rename tag across all unlocked notes
      delete <tag>                      Remove tag from all unlocked notes
    """

    static let searchHelp = """
    USAGE:
      aexus search <query> [--scope all|notes|attachments|study|workspace|mindmap|drawio] [--folder <id>] [--limit <N>]

    Search note text, attachment filenames and OCR, Study, Workspace, MindMap, and Draw.io.
    Attachment results include the source note and, when available, the document segment ID.
    """

    static let backupHelp = """
    USAGE:
      aexus backup <action> [options]

    ACTIONS:
      create <destPath>                 Export a full .aexusbackup bundle
      restore <bundlePath>              Restore a .aexusbackup bundle into the target DB
      inspect <bundlePath>              Inspect manifest summary of a .aexusbackup bundle
    """

    static let guiHelp = """
    USAGE:
      aexus gui <action> [options]

    ACTIONS:
      open [target]                     Open Aexus-Note.app or deep-link (note:<id>, drawio:<id>, new, quick-note, aexus://...)
      reload [--entity <name>]          Broadcast com.aexus.notes.databaseDidMutate live reload signal
      focus                             Bring /Applications/Aexus-Note.app to foreground
    """

    // MARK: - Status & Doctor

    struct StatusPayload: Encodable {
        let databasePath: String
        let attachmentsPath: String
        let schemaVersion: Int
        let journalMode: String
        let dataVersion: Int
        let counts: [String: Int]
    }

    static func runStatus(args: [String], ctx: CLIContext) throws {
        _ = try CLIArgumentParser.parseSubcommandArgs(args)
        let db = try ctx.openDatabase()
        let noteRepo = try ctx.noteRepository()
        let studyRepo = try ctx.studyRepository()
        let wsRepo = try ctx.workspaceRepository()
        let bpRepo = try ctx.blockPageRepository()
        let mmRepo = try ctx.mindMapRepository()
        let drawioRepo = try ctx.drawioRepository()
        let clRepo = try ctx.crossLinkRepository()

        // Count metadata projections without retaining document bodies or all collections together.
        let activeNoteCount = try noteRepo.fetchNoteSummaries(includeDeleted: false).count
        let deletedNoteCount = try noteRepo.fetchRecentlyDeletedNoteSummaries().count
        let folderCount = try noteRepo.fetchAllFolders().count
        let tagCount = try noteRepo.fetchAllTags().count
        let attachmentCount = try noteRepo.fetchAllAttachments().count
        let noteLinkCount = try noteRepo.fetchAllLinks().count
        let studyDocumentCount = try studyRepo.fetchDocumentSummaries().count
        let studyExcerptCount = try studyRepo.fetchAllExcerpts().count
        let studyFlashcardCount = try studyRepo.fetchAllFlashcards().count
        let blockPageCount = try bpRepo.fetchPageSummaries(
            includeDeleted: false, includeTemplates: false, includeSyncedSources: false
        ).count
        let workspaceDatabaseCount = try wsRepo.fetchDatabases().count
        let workspaceItemCount = try wsRepo.fetchAllItems().count
        let mindMapCount = try mmRepo.fetchDocumentSummaries().count
        let drawioDiagramCount = try drawioRepo.fetchDiagramSummaries().count
        let crossLinkCount = try clRepo.fetchAllLinks().count

        let counts: [String: Int] = [
            "notes": activeNoteCount,
            "deletedNotes": deletedNoteCount,
            "folders": folderCount,
            "tags": tagCount,
            "attachments": attachmentCount,
            "noteLinks": noteLinkCount,
            "studyDocuments": studyDocumentCount,
            "studyExcerpts": studyExcerptCount,
            "studyFlashcards": studyFlashcardCount,
            "blockPages": blockPageCount,
            "workspaceDatabases": workspaceDatabaseCount,
            "workspaceItems": workspaceItemCount,
            "mindMaps": mindMapCount,
            "drawioDiagrams": drawioDiagramCount,
            "crossLinks": crossLinkCount
        ]

        let payload = StatusPayload(
            databasePath: db.databaseURL.path,
            attachmentsPath: ctx.attachmentStore().attachmentsRootURL.path,
            schemaVersion: try db.currentSchemaVersion(),
            journalMode: try db.currentJournalMode(),
            dataVersion: try db.dataVersion(),
            counts: counts
        )

        ctx.emitSuccess(payload) {
            var lines = [
                "Database:    \(payload.databasePath)",
                "Attachments: \(payload.attachmentsPath)",
                "Schema:      v\(payload.schemaVersion) (journal=\(payload.journalMode), data_version=\(payload.dataVersion))",
                "Counts:"
            ]
            for key in counts.keys.sorted() {
                lines.append("  \(key): \(counts[key] ?? 0)")
            }
            return lines.joined(separator: "\n")
        }
    }

    struct DoctorPayload: Encodable {
        let healthy: Bool
        let integrityCheck: String
        let schemaVersion: Int
        let journalMode: String
        let missingAttachments: [String]
        let brokenCrossLinks: [String]
        let prunedCrossLinks: Int
    }

    static func runDoctor(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, boolFlags: ["prune-links"])
        let db = try ctx.openDatabase()
        let noteRepo = try ctx.noteRepository()
        let clRepo = try ctx.crossLinkRepository()

        let integrity = try db.integrityCheck()
        let schemaVersion = try db.currentSchemaVersion()
        let journalMode = try db.currentJournalMode()

        var missingAttachments: [String] = []
        for att in try noteRepo.fetchAllAttachments() {
            if let url = try? noteRepo.attachmentStore.validatedFileURL(relativePath: att.relativePath),
               FileManager.default.fileExists(atPath: url.path) {
                continue
            }
            missingAttachments.append("\(att.id.uuidString):\(att.relativePath)")
        }

        let brokenCrossLinks = try findBrokenCrossLinks(db: db, clRepo: clRepo)
        var prunedCount = 0
        if parsed.flags.contains("prune-links") && !brokenCrossLinks.isEmpty {
            prunedCount = try clRepo.pruneOrphanedLinks()
            ctx.notifyMutation(entity: "cross_link")
        }

        let healthy = integrity.lowercased() == "ok"
            && schemaVersion == DatabaseManager.currentSchemaVersion
            && journalMode.lowercased() == "wal"
            && missingAttachments.isEmpty
            && (brokenCrossLinks.isEmpty || prunedCount == brokenCrossLinks.count)

        let payload = DoctorPayload(
            healthy: healthy,
            integrityCheck: integrity,
            schemaVersion: schemaVersion,
            journalMode: journalMode,
            missingAttachments: missingAttachments,
            brokenCrossLinks: brokenCrossLinks,
            prunedCrossLinks: prunedCount
        )

        ctx.emitSuccess(payload) {
            var lines = [
                "Healthy:            \(healthy ? "YES" : "NO")",
                "integrity_check:    \(integrity)",
                "schema_version:     v\(schemaVersion)",
                "journal_mode:       \(journalMode)",
                "missingAttachments: \(missingAttachments.count)",
                "brokenCrossLinks:   \(brokenCrossLinks.count)"
            ]
            if prunedCount > 0 {
                lines.append("prunedCrossLinks:   \(prunedCount)")
            }
            return lines.joined(separator: "\n")
        }
    }

    private static func findBrokenCrossLinks(db: DatabaseManager, clRepo: CrossLinkRepository) throws -> [String] {
        let links = try clRepo.fetchAllLinks()
        guard !links.isEmpty else { return [] }

        let existingNotes = Set((try NoteRepository(database: db).fetchAllNotes(includeDeleted: true)).map(\.id))
        let existingStudyDocs = Set((try StudyRepository(database: db).fetchAllDocuments()).map(\.id))
        let existingExcerpts = Set((try StudyRepository(database: db).fetchAllExcerpts()).map(\.id))
        let existingCards = Set((try StudyRepository(database: db).fetchAllFlashcards()).map(\.id))
        let existingPages = Set((try BlockPageRepository(database: db).fetchAllPages(includeDeleted: true, includeTemplates: true, includeSyncedSources: true)).map(\.id))
        let existingDBs = Set((try WorkspaceRepository(database: db).fetchDatabases()).map(\.id))
        let existingItems = Set((try WorkspaceRepository(database: db).fetchAllItems()).map(\.id))
        let mindMaps = try MindMapRepository(database: db).fetchAllDocuments()
        let existingMindMaps = Set(mindMaps.map(\.id))
        let existingMindMapNodes = Set(mindMaps.flatMap { $0.nodes.map(\.id) })
        let existingDrawios = Set((try DrawioRepository(database: db).fetchAllDiagrams()).map(\.id))

        func exists(_ kind: CrossLinkEntityKind, _ id: UUID) -> Bool {
            switch kind {
            case .note: return existingNotes.contains(id)
            case .studyDocument: return existingStudyDocs.contains(id)
            case .studyExcerpt: return existingExcerpts.contains(id)
            case .studyFlashcard: return existingCards.contains(id)
            case .blockPage: return existingPages.contains(id)
            case .workspaceDatabase: return existingDBs.contains(id)
            case .workspaceItem: return existingItems.contains(id)
            case .mindMap: return existingMindMaps.contains(id)
            case .mindMapNode: return existingMindMapNodes.contains(id) || existingMindMaps.contains(id)
            case .drawioDiagram: return existingDrawios.contains(id)
            }
        }

        var broken: [String] = []
        for link in links {
            if !exists(link.sourceKind, link.sourceId) || !exists(link.targetKind, link.targetId) {
                broken.append(link.id.uuidString)
            }
        }
        return broken
    }

    // MARK: - Folders

    static func runFolder(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(folderHelp); return }
            throw CLIError.usage("Missing folder action. Run 'aexus folder --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(folderHelp); return }
        let repo = try ctx.noteRepository()

        switch action {
        case "list":
            _ = try CLIArgumentParser.parseSubcommandArgs(rest)
            let folders = try repo.fetchAllFolders()
            ctx.emitSuccess(folders) {
                if folders.isEmpty { return "No folders." }
                return folders.map { f in
                    let parent = f.parentId?.uuidString ?? "root"
                    return "\(f.id.uuidString)\t\(f.name)\tparent:\(parent)"
                }.joined(separator: "\n")
            }
        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["parent", "icon", "color"])
            guard let name = parsed.positionals.first, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Usage: aexus folder create <name> [--parent <id>] [--icon <sf>] [--color <#hex>]")
            }
            let parentId = try parsed.values["parent"].map { try CLIContext.parseUUID($0, label: "parent folder") }
            let folder = try repo.createFolder(
                name: name,
                parentId: parentId,
                icon: parsed.values["icon"] ?? "folder",
                colorHex: parsed.values["color"]
            )
            ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(folder) { "\(folder.id.uuidString)\t\(folder.name)" }
        case "rename":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard parsed.positionals.count >= 2 else {
                throw CLIError.usage("Usage: aexus folder rename <id> <newName>")
            }
            let newName = parsed.positionals[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty else {
                throw CLIError.usage("Folder name cannot be empty.")
            }
            let id = try CLIContext.parseUUID(parsed.positionals[0], label: "folder")
            guard var folder = try repo.fetchFolder(id: id) else {
                throw CLIError.notFound("Folder not found: \(id.uuidString)")
            }
            folder.name = newName
            try repo.updateFolder(folder)
            let updated = try repo.fetchFolder(id: id) ?? folder
            ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(updated) { "\(updated.id.uuidString)\t\(updated.name)" }
        case "sort":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard (1...2).contains(parsed.positionals.count), let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus folder sort <id> [manual|dateEdited|dateCreated|title|inherit]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            guard var folder = try repo.fetchFolder(id: id) else {
                throw CLIError.notFound("Folder not found: \(id.uuidString)")
            }
            if parsed.positionals.count == 2 {
                let raw = parsed.positionals[1]
                if raw.lowercased() == "inherit" {
                    folder.sortPreference = nil
                } else if let option = NoteSortOption.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame }) {
                    folder.sortPreference = option
                } else {
                    throw CLIError.usage("Choose manual, dateEdited, dateCreated, title, or inherit.")
                }
                try repo.updateFolder(folder)
                ctx.notifyMutation(entity: "folder")
            }
            ctx.emitSuccess(folder) { "\(folder.name)\t\(folder.sortPreference?.rawValue ?? "inherit")" }
        case "move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["parent"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus folder move <id> [--parent <newParentId|root>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            let rawParent = parsed.values["parent"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil)
            let newParentId: UUID?
            if let rawParent, rawParent.lowercased() != "root", rawParent.lowercased() != "none" {
                newParentId = try CLIContext.parseUUID(rawParent, label: "parent folder")
            } else {
                newParentId = nil
            }
            try repo.moveFolder(id: id, newParentId: newParentId)
            let updated = try repo.fetchFolder(id: id)
            ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(updated) { "Moved folder \(id.uuidString) -> \(newParentId?.uuidString ?? "root")" }
        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus folder delete <id>")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "folder")
            try repo.deleteFolder(id: id)
            ctx.notifyMutation(entity: "folder")
            ctx.emitSuccess(["deletedId": id.uuidString]) { "Deleted folder \(id.uuidString)" }
        default:
            throw CLIError.usage("Unknown folder action '\(action)'.")
        }
    }

    // MARK: - Tags

    struct TagEntry: Encodable {
        let tag: String
        let count: Int
    }

    static func runTag(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(tagHelp); return }
            throw CLIError.usage("Missing tag action. Run 'aexus tag --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(tagHelp); return }
        let repo = try ctx.noteRepository()

        switch action {
        case "list":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["query"])
            let query = parsed.values["query"]?.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)) ?? ""
            let tags = try repo.fetchAllTags()
                .filter { query.isEmpty || $0.tag.localizedCaseInsensitiveContains(query) }
                .map { TagEntry(tag: $0.tag, count: $0.count) }
            ctx.emitSuccess(tags) {
                if tags.isEmpty { return "No tags." }
                return tags.map { "#\($0.tag)\t(\($0.count))" }.joined(separator: "\n")
            }
        case "notes":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard !parsed.positionals.isEmpty else { throw CLIError.usage("Usage: aexus tag notes <tag> [<tag>…]") }
            let filter = SmartFolder(name: "", rules: parsed.positionals.map(SmartFolderRule.tag))
            let notes = try SmartFolderEvaluator.evaluate(filter, notes: repo.fetchAllNotes(), attachments: [])
            ctx.emitSuccess(notes) { notes.map { "\($0.id)\t\($0.title)" }.joined(separator: "\n") }
        case "rename":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard parsed.positionals.count >= 2 else {
                throw CLIError.usage("Usage: aexus tag rename <oldTag> <newTag>")
            }
            let updated = try repo.renameTag(from: parsed.positionals[0], to: parsed.positionals[1])
            ctx.notifyMutation(entity: "tag")
            ctx.emitSuccess(["updatedNotes": updated]) { "Renamed tag in \(updated) note(s)." }
        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            guard let target = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus tag delete <tag>")
            }
            let updated = try repo.deleteTag(target)
            ctx.notifyMutation(entity: "tag")
            ctx.emitSuccess(["updatedNotes": updated]) { "Removed tag from \(updated) note(s)." }
        default:
            throw CLIError.usage("Unknown tag action '\(action)'.")
        }
    }

    // MARK: - Multi-Entity Search

    struct SearchHit: Encodable {
        let scope: String
        let id: String
        let title: String
        let snippet: String
        let uri: String
        var attachmentId: UUID? = nil
        var noteId: UUID? = nil
        var paragraphId: UUID? = nil
        var segmentId: UUID? = nil
        var canvasId: UUID? = nil
        var pageId: String? = nil
        var cellId: String? = nil
        var topicId: UUID? = nil
        var location: String? = nil
    }

    static func runSearch(args: [String], ctx: CLIContext) throws {
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: ["scope", "folder", "limit"])
        guard let query = parsed.positionals.first, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError.usage("Usage: aexus search <query> [--scope all|notes|attachments|study|workspace|mindmap|drawio] [--folder <id>] [--limit <N>]")
        }
        let scope = (parsed.values["scope"] ?? "all").lowercased()
        let allowedScopes = Set(["all", "notes", "attachments", "study", "workspace", "mindmap", "drawio"])
        guard allowedScopes.contains(scope) else {
            throw CLIError.usage("Invalid --scope '\(scope)'. Expected: all, notes, attachments, study, workspace, mindmap, drawio.")
        }
        let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
        let limit = parsed.values["limit"].flatMap(Int.init) ?? 50
        let db = try ctx.openDatabase()

        var hits: [SearchHit] = []
        let qLower = query.lowercased()

        if scope == "all" || scope == "notes" || scope == "attachments" {
            let noteRepo = try ctx.noteRepository()
            let engine = SearchEngine(repository: noteRepo, database: db)
            let results = scope == "attachments" ? [] : try engine.search(query: query, folderId: folderId, limit: limit)
            let attachments = scope == "notes" ? [] : try engine.searchAttachments(query: query, folderId: folderId, limit: limit)
            let attachmentOnlyNotes = try engine.attachmentOnlyNoteIds(query: query, notes: results, attachments: attachments)
            for res in results where !attachmentOnlyNotes.contains(res.id) {
                let paragraphId = res.note.document.paragraphId(
                    matchingSearchSnippet: res.highlightedSnippet, terms: res.matchedTerms
                )
                hits.append(SearchHit(
                    scope: "note",
                    id: res.note.id.uuidString,
                    title: res.note.title.isEmpty ? "Untitled" : res.note.title,
                    snippet: res.highlightedSnippet,
                    uri: AexusEntityURI(
                        kind: .note, entityId: res.note.id, subId: paragraphId?.uuidString, title: res.note.title
                    ).urlString,
                    paragraphId: paragraphId
                ))
            }
            let attachmentHits = attachments.prefix(max(0, limit - hits.count))
            let owners = try noteRepo.fetchNotes(ids: attachmentHits.map(\.attachment.noteId), includeDeleted: false)
            let ownersById = Dictionary(uniqueKeysWithValues: owners.map { ($0.id, $0) })
            for result in attachmentHits {
                let file = result.attachment
                let segmentId = ownersById[file.noteId]?.document.segmentId(forAttachment: file.id)
                hits.append(SearchHit(
                    scope: "attachment",
                    id: file.id.uuidString,
                    title: file.filename,
                    snippet: result.highlightedSnippet,
                    uri: AexusEntityURI(
                        kind: .note, entityId: file.noteId, subId: segmentId?.uuidString, title: result.noteTitle
                    ).urlString,
                    attachmentId: file.id,
                    noteId: file.noteId,
                    segmentId: segmentId
                ))
            }
        }

        if scope == "all" || scope == "study" {
            let studyRepo = try ctx.studyRepository()
            for doc in try studyRepo.fetchAllDocuments() where doc.title.lowercased().contains(qLower) || doc.filePath.lowercased().contains(qLower) {
                hits.append(SearchHit(
                    scope: "studyDoc",
                    id: doc.id.uuidString,
                    title: doc.title,
                    snippet: "\(doc.format.badgeLabel) · \(doc.pageCount)p",
                    uri: AexusEntityURI(kind: .studyDocument, entityId: doc.id, title: doc.title).urlString
                ))
            }
            for ex in try studyRepo.searchExcerpts(query: query) {
                hits.append(SearchHit(
                    scope: "studyExcerpt",
                    id: ex.id.uuidString,
                    title: ex.displayTitle,
                    snippet: ex.quoteText.isEmpty ? ex.commentText : ex.quoteText,
                    uri: AexusEntityURI(kind: .studyExcerpt, entityId: ex.id, pageIndex: ex.pageIndex, title: ex.displayTitle).urlString
                ))
            }
        }

        if scope == "all" || scope == "workspace" {
            let bpRepo = try ctx.blockPageRepository()
            let pages = try bpRepo.fetchAllPages(includeDeleted: false, includeTemplates: false, includeSyncedSources: false)
            let titlesById = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0.displayTitle) })
            let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            var foldersById: [UUID: String]?
            for page in pages where hits.count < limit {
                let matches = page.searchMatches(terms: terms, limit: limit - hits.count)
                guard !matches.isEmpty else { continue }
                if page.folderId != nil, foldersById == nil {
                    let folders = try ctx.noteRepository().fetchAllFolders()
                    foldersById = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.name) })
                }
                let parentTitle = page.parentPageId.flatMap { titlesById[$0] }
                    ?? page.folderId.flatMap { foldersById?[$0] }
                for match in matches {
                    let blockId = match.blockId?.uuidString
                    let uri = AexusEntityURI(kind: .blockPage, entityId: page.id, subId: blockId, title: page.displayTitle)
                    let path = [parentTitle, match.location].compactMap { $0 }.joined(separator: " · ")
                    hits.append(SearchHit(
                        scope: blockId == nil ? "blockPage" : "blockPageBlock",
                        id: blockId ?? page.id.uuidString,
                        title: page.displayTitle,
                        snippet: match.snippet,
                        uri: uri.urlString,
                        pageId: blockId == nil ? nil : page.id.uuidString,
                        location: path.isEmpty ? nil : path
                    ))
                }
            }
            let wsRepo = try ctx.workspaceRepository()
            for item in try wsRepo.fetchAllItems() where item.title.lowercased().contains(qLower) || item.notes.lowercased().contains(qLower) {
                hits.append(SearchHit(
                    scope: "workspaceItem",
                    id: item.id.uuidString,
                    title: item.title,
                    snippet: item.notes,
                    uri: AexusEntityURI(kind: .workspaceItem, entityId: item.id, title: item.title).urlString
                ))
            }
        }

        let canvasQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func canvasScore(_ title: String, _ detail: String) -> Double? {
            if title.localizedCaseInsensitiveContains(canvasQuery) { return 2 }
            return detail.localizedCaseInsensitiveContains(canvasQuery) ? 1 : nil
        }

        if scope == "all" || scope == "mindmap" {
            for map in try ctx.mindMapRepository().fetchAllDocuments() {
                if map.title.localizedCaseInsensitiveContains(canvasQuery) {
                    hits.append(SearchHit(
                        scope: "mindmap",
                        id: map.id.uuidString,
                        title: map.title,
                        snippet: "\(map.nodeCount) topics (\(map.structureRaw))",
                        uri: AexusEntityURI(kind: .mindMap, entityId: map.id, title: map.title).urlString
                    ))
                }
                for match in CanvasSearch.topics(in: map, score: canvasScore) {
                    hits.append(SearchHit(
                        scope: "mindmap",
                        id: match.topic.id.uuidString,
                        title: match.topic.displayTitle,
                        snippet: match.snippet,
                        uri: match.uri(documentID: map.id).urlString,
                        canvasId: map.id,
                        topicId: match.topic.id,
                        location: match.location
                    ))
                }
            }
        }

        if scope == "all" || scope == "drawio" {
            let repository = try ctx.drawioRepository()
            let bindings = try repository.fetchAllBindings()
            let bindingsByDiagram = Dictionary(grouping: bindings, by: \.diagramId)
            let readableNotes = try repository.fetchBindingNoteSearchText()
            for diagram in try repository.fetchAllDiagrams() {
                if diagram.title.localizedCaseInsensitiveContains(canvasQuery) {
                    hits.append(SearchHit(
                        scope: "drawio",
                        id: diagram.id.uuidString,
                        title: diagram.title,
                        snippet: "\(diagram.nodeCount) nodes, \(diagram.edgeCount) edges",
                        uri: AexusEntityURI(kind: .drawioDiagram, entityId: diagram.id, title: diagram.title).urlString
                    ))
                }
                let boundNotes = CanvasSearch.drawioNoteIDsByPage(bindingsByDiagram[diagram.id] ?? [])
                for shape in CanvasSearch.drawioShapes(in: diagram) {
                    let noteID = boundNotes[shape.pageId]?[shape.cellId] ?? shape.noteId
                    let note = noteID.flatMap { readableNotes[$0] }
                    guard let match = shape.match(noteTitle: note?.title, noteSnippet: note?.snippet, score: canvasScore) else { continue }
                    let uri = shape.uri(diagramID: diagram.id, title: match.title)
                    hits.append(SearchHit(
                        scope: "drawio",
                        id: "\(diagram.id):\(shape.pageId):\(shape.cellId)",
                        title: match.title,
                        snippet: match.snippet,
                        uri: uri.urlString,
                        noteId: note == nil ? nil : noteID,
                        canvasId: diagram.id,
                        pageId: shape.pageId,
                        cellId: shape.cellId,
                        location: "\(shape.pageName) · \(diagram.title)"
                    ))
                }
            }
        }

        if hits.count > limit {
            hits = Array(hits.prefix(limit))
        }

        ctx.emitSuccess(hits) {
            if hits.isEmpty { return "No matches for '\(query)'." }
            return hits.map { hit in
                let location = hit.location.map { "\($0)\t" } ?? ""
                return "[\(hit.scope)] \(hit.id)\t\(hit.title)\t\(location)\(hit.snippet.prefix(80))"
            }.joined(separator: "\n")
        }
    }

    // MARK: - Backup

    struct BackupInspectPayload: Encodable {
        let bundlePath: String
        let schemaVersion: Int
        let exportedAt: Date
        let counts: [String: Int]
    }

    static func runBackup(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(backupHelp); return }
            throw CLIError.usage("Missing backup action. Run 'aexus backup --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(backupHelp); return }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
        let manager = BackupManager()

        switch action {
        case "create":
            guard let destRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus backup create <destPath>")
            }
            let repo = try ctx.noteRepository()
            let destURL = DatabaseManager.resolveEnvironmentPath(destRaw, isDirectory: true)
            let createdURL = try manager.exportBackup(from: repo, to: destURL)
            ctx.emitSuccess(["bundlePath": createdURL.path]) { "Exported backup to \(createdURL.path)" }
        case "restore":
            guard let srcRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus backup restore <bundlePath>")
            }
            let repo = try ctx.noteRepository()
            let srcURL = DatabaseManager.resolveEnvironmentPath(srcRaw, isDirectory: true)
            guard FileManager.default.fileExists(atPath: srcURL.path) else {
                throw CLIError.notFound("Backup path not found: \(srcURL.path)")
            }
            guard FileManager.default.fileExists(atPath: srcURL.appendingPathComponent("manifest.json").path) else {
                throw CLIError.usage("Corrupt or invalid backup bundle (missing manifest.json) at \(srcURL.path)")
            }
            try manager.restoreBackup(from: srcURL, into: repo)
            ctx.notifyMutation(entity: "backup_restore")
            ctx.emitSuccess(["restoredFrom": srcURL.path]) { "Restored backup from \(srcURL.path)" }
        case "inspect":
            guard let srcRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus backup inspect <bundlePath>")
            }
            let srcURL = DatabaseManager.resolveEnvironmentPath(srcRaw, isDirectory: true)
            let manifestURL = srcURL.appendingPathComponent("manifest.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {
                throw CLIError.notFound("Backup manifest.json not found at \(srcURL.path)")
            }
            let data = try Data(contentsOf: manifestURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let manifest = try decoder.decode(BackupManifest.self, from: data)
            let counts: [String: Int] = [
                "folders": manifest.folders.count,
                "notes": manifest.notes.count,
                "attachments": manifest.attachments.count,
                "versions": manifest.versions.count,
                "studyDocuments": manifest.studyDocuments?.count ?? 0,
                "studyExcerpts": manifest.studyExcerpts?.count ?? 0,
                "studyFlashcards": manifest.studyFlashcards?.count ?? 0,
                "blockPages": manifest.blockPages?.count ?? 0,
                "workspaceDatabases": manifest.workspaceDatabases?.count ?? 0,
                "workspaceItems": manifest.workspaceItems?.count ?? 0,
                "mindMapDocuments": manifest.mindMapDocuments?.count ?? 0,
                "drawioDiagrams": manifest.drawioDiagrams?.count ?? 0,
                "entityCrossLinks": manifest.entityCrossLinks?.count ?? 0
            ]
            let payload = BackupInspectPayload(
                bundlePath: srcURL.path,
                schemaVersion: manifest.schemaVersion,
                exportedAt: manifest.exportedAt,
                counts: counts
            )
            ctx.emitSuccess(payload) {
                var lines = [
                    "Bundle: \(srcURL.path)",
                    "Manifest Schema: v\(manifest.schemaVersion)",
                    "Exported At: \(manifest.exportedAt)"
                ]
                for k in counts.keys.sorted() {
                    lines.append("  \(k): \(counts[k] ?? 0)")
                }
                return lines.joined(separator: "\n")
            }
        default:
            throw CLIError.usage("Unknown backup action '\(action)'.")
        }
    }

    // MARK: - GUI Bridge

    static func runGUI(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(guiHelp); return }
            throw CLIError.usage("Missing gui action. Run 'aexus gui --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(guiHelp); return }

        switch action {
        case "open":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["yes", "y", "force"])
            let target = parsed.positionals.first
            let urlToOpen: String?
            if let target {
                if target.hasPrefix("aexus-notes://") || target.hasPrefix("aexus://") {
                    urlToOpen = target
                } else if target.hasPrefix("note:") {
                    urlToOpen = "aexus-notes://note/\(target.dropFirst("note:".count))"
                } else if target.hasPrefix("drawio:") {
                    urlToOpen = "aexus-notes://drawio/\(target.dropFirst("drawio:".count))"
                } else if target == "new" || target == "quick-note" {
                    urlToOpen = "aexus-notes://\(target)"
                } else {
                    throw CLIError.usage("Unsupported gui open target '\(target)'.")
                }
            } else {
                urlToOpen = nil
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            if let urlToOpen {
                proc.arguments = [urlToOpen]
            } else {
                proc.arguments = ["-a", "/Applications/Aexus-Note.app"]
            }
            try proc.run()
            proc.waitUntilExit()
            ctx.emitSuccess(["launched": AnyEncodable(urlToOpen ?? "/Applications/Aexus-Note.app"), "exitCode": AnyEncodable(Int(proc.terminationStatus))]) {
                "Opened \(urlToOpen ?? "/Applications/Aexus-Note.app")"
            }
        case "reload":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["entity"])
            let entity = parsed.values["entity"] ?? "manual_reload"
            ctx.notifyMutation(entity: entity)
            ctx.emitSuccess(["notified": AnyEncodable(true), "dbPath": AnyEncodable(ctx.databaseURL.path), "entity": AnyEncodable(entity)]) {
                "Posted com.aexus.notes.databaseDidMutate (entity=\(entity))"
            }
        case "focus":
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", "/Applications/Aexus Notes.app"]
            try proc.run()
            proc.waitUntilExit()
            ctx.emitSuccess(["focused": "/Applications/Aexus-Note.app"]) {
                "Focused /Applications/Aexus-Note.app"
            }
        default:
            throw CLIError.usage("Unknown gui action '\(action)'.")
        }
    }
}
