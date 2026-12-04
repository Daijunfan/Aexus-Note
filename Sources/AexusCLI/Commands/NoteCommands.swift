import Foundation
import AexusCore

private protocol CLINoteListMetadata {
    var id: UUID { get }
    var folderId: UUID { get }
    var title: String { get }
    var isPinned: Bool { get }
    var isLocked: Bool { get }
    var isDeleted: Bool { get }
    var isQuickNote: Bool { get }
    var tags: [String] { get }
}

extension Note: CLINoteListMetadata {}
extension AexusCore.NoteSummary: CLINoteListMetadata {}

enum NoteCommands {
    static let rootHelp = """
    USAGE:
      aexus note <action> [options]

    ACTIONS:
      list [--folder <id>] [--deleted] [--pinned] [--quick-note] [--tag <name>]
      get <id> [--format text|md|json] [--password <pw>] [--meta-only]
      create [--title <t>] [--body <md|text>] [--file <path|->] [--folder <id>] [--pin] [--quick-note] [--tag <t> ...]
      update <id> [--title <t>] [--body <md|text>] [--file <path|->] [--append <text>]
      update <id> --document <path|->    Write back JSON from note export --format json or a NoteDocument
      update <id> --append-sketch <path|->  Append an editable sketch from SketchPayload JSON
      delete <id>                       Soft-delete note to Recently Deleted
      restore <id> [--folder <id>]      Restore soft-deleted note
      purge [--id <id> | --older-than-days <N>]   Permanently delete note(s)
      move <id> --folder <folderId>     Move note to another folder
      pin <id> [--on | --off]           Pin, unpin, or toggle pin
      tag <id> [--add <t>] [--remove <t>]
      lock <id> --password <pw>         AES-GCM encrypt & lock note
      unlock <id> --password <pw> [--remove]
      versions <id> [--snapshot <reason>]
      restore-version <versionId>       Restore a saved version snapshot
      duplicate <id>
      export-all --out <directory>     Export active, unlocked notes in their folder hierarchy as Markdown
      export <id> [--format md|text|html|json] [--out <path>]
      import <path> [--folder <id>]     Import .md/.txt/.html/.rtf or directory
    """

    static func run(args: [String], ctx: CLIContext) throws {
        guard let action = args.first?.lowercased() else {
            if ctx.parsed.help { print(rootHelp); return }
            throw CLIError.usage("Missing note action. Run 'aexus note --help'.")
        }
        let rest = Array(args.dropFirst())
        if ctx.parsed.help { print(rootHelp); return }

        let repo = try ctx.noteRepository()
        let io = ImportExportService()

        switch action {
        case "list":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["folder", "tag"],
                boolFlags: ["deleted", "pinned", "quick-note"]
            )
            let includeDeleted = parsed.flags.contains("deleted")
            if !ctx.parsed.json && (includeDeleted || parsed.values["folder"] == nil) {
                let summaries = includeDeleted
                    ? try repo.fetchRecentlyDeletedNoteSummaries()
                    : try repo.fetchNoteSummaries(includeDeleted: false)
                let filtered = filterList(summaries, flags: parsed.flags, rawTag: parsed.values["tag"])
                if !ctx.parsed.quiet { print(listText(filtered)) }
                return
            }
            var notes: [Note]
            if includeDeleted {
                notes = try repo.fetchRecentlyDeletedNotes()
            } else if let fRaw = parsed.values["folder"] {
                let fid = try CLIContext.parseUUID(fRaw, label: "folder")
                notes = try repo.fetchNotes(inFolder: fid, includeDeleted: false)
                let settings = try repo.loadSettings()
                let option = try repo.fetchFolder(id: fid)?.sortPreference ?? settings.defaultSort
                notes = option.sortNotes(notes, ascending: settings.sortDirection == .ascending, pinnedFirst: option != .manual)
            } else {
                notes = try repo.fetchAllNotes(includeDeleted: false)
            }
            notes = filterList(notes, flags: parsed.flags, rawTag: parsed.values["tag"])
            ctx.emitSuccess(notes) { listText(notes) }

        case "get":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["format", "password"],
                boolFlags: ["meta-only"]
            )
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note get <id> [--format text|md|json] [--password <pw>] [--meta-only]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard var note = try repo.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            if note.isLocked {
                if let pw = parsed.values["password"], !pw.isEmpty {
                    note = try repo.unlockNote(id: id, password: pw)
                } else if !parsed.flags.contains("meta-only") {
                    let titleLabel = note.title.isEmpty ? id.uuidString : note.title
                    throw CLIError.usage(
                        "Note '\(titleLabel)' is locked. Pass --password <pw> or run 'aexus note unlock'.",
                        code: "note_locked"
                    )
                }
            }
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "text").lowercased()
            switch fmt {
            case "md", "markdown":
                let md = io.exportMarkdown(note)
                ctx.emitRawOrJSON(raw: md, jsonPayload: note)
            case "json":
                try ctx.emitJSONRepresentation(note)
            case "text", "txt":
                ctx.emitSuccess(note) {
                    var out = [
                        "ID:      \(note.id.uuidString)",
                        "Title:   \(note.title)",
                        "Folder:  \(note.folderId.uuidString)",
                        "Tags:    \(note.tags.joined(separator: ", "))",
                        "Pinned:  \(note.isPinned)  Locked: \(note.isLocked)  Deleted: \(note.isDeleted)"
                    ]
                    if !note.plainText.isEmpty {
                        out.append("---")
                        out.append(note.plainText)
                    }
                    return out.joined(separator: "\n")
                }
            default:
                throw CLIError.usage("Unsupported note get format '\(fmt)'. Expected: text, md, json.")
            }

        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "body", "file", "folder"],
                multiValueOptions: ["tag"],
                boolFlags: ["pin", "quick-note"]
            )
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            var title = parsed.values["title"] ?? (parsed.positionals.first ?? "")
            var rawBody = ""
            if let filePath = parsed.values["file"] {
                rawBody = try CLIContext.readTextInput(filePath: filePath)
            } else if let inlineBody = parsed.values["body"] {
                rawBody = inlineBody
            }

            let tags = parsed.multiValues["tag"] ?? []
            var markdownSource = ""
            if !title.isEmpty && !rawBody.isEmpty {
                let trimmedBody = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedBody.hasPrefix("# ") {
                    markdownSource = rawBody
                } else {
                    markdownSource = "# \(title)\n\n\(rawBody)"
                }
            } else if !rawBody.isEmpty {
                markdownSource = rawBody
            } else if !title.isEmpty {
                markdownSource = "# \(title)"
            }
            if !tags.isEmpty {
                let tagLine = tags.map { $0.hasPrefix("#") ? $0 : "#\($0)" }.joined(separator: " ")
                markdownSource += (markdownSource.isEmpty ? "" : "\n\n") + tagLine
            }

            let quickNote = parsed.flags.contains("quick-note")
            let doc: NoteDocument
            if markdownSource.isEmpty {
                let style = try repo.loadSettings().newNoteStartsWith
                doc = .empty(defaultParagraphStyle: style)
            } else {
                doc = io.parseMarkdown(markdownSource)
            }
            if title.isEmpty {
                title = LinkAndTagParser.analyze(document: doc).title
            }
            let created = try repo.createNote(
                inFolder: folderId,
                title: title,
                document: doc,
                isPinned: parsed.flags.contains("pin"),
                isQuickNote: quickNote
            )
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(created) { "\(created.id.uuidString)\t\(created.title)" }

        case "duplicate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard parsed.positionals.count == 1, let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note duplicate <id>")
            }
            let copy = try repo.duplicateNote(id: CLIContext.parseUUID(idRaw, label: "note"))
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(copy) { "\(copy.id.uuidString)\t\(copy.title)" }

        case "update":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                rest,
                valueOptions: ["title", "body", "file", "append", "document", "append-sketch"]
            )
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note update <id> [--title <t>] [--body <text>] [--file <path|->] [--append <text>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard var note = try repo.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            guard !note.isLocked else {
                throw CLIError.usage("Cannot update a locked note directly; unlock --remove first.")
            }

            let documentPath = parsed.values["document"]
            let sketchPath = parsed.values["append-sketch"]
            if documentPath != nil || sketchPath != nil {
                guard parsed.values.count == 1 else {
                    throw CLIError.usage("Use --document or --append-sketch by itself.")
                }
                let previous = note.document
                if let documentPath {
                    note.document = try readStructuredInput(DocumentInput.self, path: documentPath).document
                    guard note.document.schemaVersion == NoteDocument.currentSchemaVersion else {
                        throw CLIError.usage("Unsupported NoteDocument schema version \(note.document.schemaVersion).")
                    }
                } else if let sketchPath {
                    let payload = try readStructuredInput(SketchPayload.self, path: sketchPath)
                    guard payload.canvasHeight > 0 else {
                        throw CLIError.usage("A sketch needs a positive canvasHeight.")
                    }
                    note.document.segments.append(.sketch(id: UUID(), sketchData: payload))
                }
                let newReferences = Set(note.document.referencedAttachmentIds).subtracting(previous.referencedAttachmentIds)
                if !newReferences.isEmpty {
                    let owned = try Set(repo.fetchAttachments(for: id).map(\.id))
                    guard newReferences.isSubset(of: owned) else {
                        throw CLIError.usage("New attachment references must point to attachments owned by the note.")
                    }
                }
            } else if let filePath = parsed.values["file"] {
                let content = try CLIContext.readTextInput(filePath: filePath)
                let newTitle = parsed.values["title"]
                if let newTitle, !content.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("# ") {
                    note.document = io.parseMarkdown("# \(newTitle)\n\n\(content)")
                } else {
                    note.document = io.parseMarkdown(content)
                }
            } else if let body = parsed.values["body"] {
                let title = parsed.values["title"] ?? note.title
                let combined = body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("# ")
                    ? body
                    : (title.isEmpty ? body : "# \(title)\n\n\(body)")
                note.document = io.parseMarkdown(combined)
            } else {
                if let newTitle = parsed.values["title"] {
                    var segs = note.document.segments
                    if case .richText(let segId, var paras)? = segs.first, !paras.isEmpty {
                        paras[0].runs = [TextRun(text: newTitle)]
                        segs[0] = .richText(id: segId, paragraphs: paras)
                    } else {
                        segs.insert(.richText(id: UUID(), paragraphs: [RichParagraph(style: .title, runs: [TextRun(text: newTitle)])]), at: 0)
                    }
                    note.document.segments = segs
                }
                if let appendText = parsed.values["append"] {
                    let appendedDoc = io.parseMarkdown(appendText)
                    note.document.segments.append(contentsOf: appendedDoc.segments)
                }
            }

            _ = try? repo.createVersionSnapshot(for: note.id, reason: "CLI Update")
            let saved = try repo.saveNote(note)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(saved) { "\(saved.id.uuidString)\t\(saved.title)" }

        case "delete":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["purge", "permanent", "force", "yes", "y"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note delete <id> [--purge|--permanent]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard try repo.fetchNote(id: id) != nil else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            let isPermanent = parsed.flags.contains("purge") || parsed.flags.contains("permanent") || parsed.flags.contains("force")
            if isPermanent {
                try repo.permanentlyDeleteNote(id: id)
                if let clRepo = try? ctx.crossLinkRepository() {
                    for link in (try? clRepo.links(for: .note, id: id)) ?? [] {
                        _ = try? clRepo.deleteLink(id: link.id)
                    }
                }
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(["deletedId": AnyEncodable(id.uuidString), "permanent": AnyEncodable(true)]) {
                    "Permanently deleted note \(id.uuidString)."
                }
            } else {
                try repo.softDeleteNote(id: id)
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(["deletedId": AnyEncodable(id.uuidString), "permanent": AnyEncodable(false)]) {
                    "Moved note \(id.uuidString) to Recently Deleted."
                }
            }

        case "restore":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["folder"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note restore <id> [--folder <id>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard try repo.fetchNote(id: id) != nil else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            try repo.restoreNote(id: id)
            if let folderId {
                _ = try repo.moveNote(id: id, toFolder: folderId)
            }
            let restored = try repo.fetchNote(id: id)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(restored) { "Restored note \(id.uuidString)." }

        case "purge":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["id", "older-than-days"])
            if let idRaw = parsed.values["id"] ?? parsed.positionals.first {
                let id = try CLIContext.parseUUID(idRaw, label: "note")
                guard try repo.fetchNote(id: id) != nil else {
                    throw CLIError.notFound("Note not found: \(id.uuidString)")
                }
                try repo.permanentlyDeleteNote(id: id)
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(["purgedId": id.uuidString]) { "Permanently deleted note \(id.uuidString)." }
            } else if let daysRaw = parsed.values["older-than-days"], let days = Int(daysRaw) {
                let count = try repo.purgeDeletedNotes(olderThanDays: days)
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(["purgedCount": count]) { "Purged \(count) deleted note(s)." }
            } else {
                throw CLIError.usage("Usage: aexus note purge <id> | --older-than-days <N>")
            }

        case "move":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["folder"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note move <id> --folder <folderId>")
            }
            guard let folderRaw = parsed.values["folder"] ?? (parsed.positionals.count > 1 ? parsed.positionals[1] : nil) else {
                throw CLIError.usage("Missing --folder <folderId>.")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            let folderId = try CLIContext.parseUUID(folderRaw, label: "folder")
            let newOrder = try repo.moveNote(id: id, toFolder: folderId)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(["noteId": AnyEncodable(id.uuidString), "folderId": AnyEncodable(folderId.uuidString), "sortOrder": AnyEncodable(newOrder)]) {
                "Moved note \(id.uuidString) to folder \(folderId.uuidString)"
            }

        case "pin":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, boolFlags: ["on", "off"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note pin <id> [--on | --off]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard var note = try repo.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            let updated: Note
            if parsed.flags.contains("on") && !note.isPinned {
                updated = try repo.togglePin(id: id)
            } else if parsed.flags.contains("off") && note.isPinned {
                updated = try repo.togglePin(id: id)
            } else if !parsed.flags.contains("on") && !parsed.flags.contains("off") {
                updated = try repo.togglePin(id: id)
            } else {
                updated = note
            }
            note = updated
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(note) { "Note \(note.id.uuidString) pinned=\(note.isPinned)" }

        case "tag":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, multiValueOptions: ["add", "remove"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note tag <id> [--add <tag>] [--remove <tag>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard var note = try repo.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            guard !note.isLocked else {
                throw CLIError.usage("Cannot edit tags on a locked note.")
            }
            let adds = parsed.multiValues["add"] ?? []
            let removes = parsed.multiValues["remove"] ?? []
            guard !adds.isEmpty || !removes.isEmpty else {
                throw CLIError.usage("Provide at least one --add <tag> or --remove <tag>.")
            }

            if !adds.isEmpty {
                let toAdd = adds.map { raw -> String in
                    let clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                    return "#\(clean)"
                }.filter { $0.count > 1 }
                if !toAdd.isEmpty {
                    let para = RichParagraph(style: .body, runs: [TextRun(text: toAdd.joined(separator: " "))])
                    if case .richText(let segId, var paras)? = note.document.segments.last {
                        paras.append(para)
                        note.document.segments[note.document.segments.count - 1] = .richText(id: segId, paragraphs: paras)
                    } else {
                        note.document.segments.append(.richText(id: UUID(), paragraphs: [para]))
                    }
                }
            }

            if !removes.isEmpty {
                for rawRem in removes {
                    let target = rawRem.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
                    guard !target.isEmpty else { continue }
                    let escaped = NSRegularExpression.escapedPattern(for: target)
                    let pattern = "(?:^|(?<=[\\s(\\[{\"'“‘]))#\(escaped)(?![A-Za-z0-9_\\-/\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}])"
                    let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
                    note.document.segments = note.document.segments.map { seg in
                        guard case .richText(let segId, let paras) = seg else { return seg }
                        let updatedParas = paras.map { p -> RichParagraph in
                            var pCopy = p
                            pCopy.runs = p.runs.map { r in
                                var rCopy = r
                                if let t = rCopy.tagName, t.caseInsensitiveCompare(target) == .orderedSame {
                                    rCopy.tagName = nil
                                }
                                if let regex {
                                    let ns = rCopy.text as NSString
                                    rCopy.text = regex.stringByReplacingMatches(
                                        in: rCopy.text,
                                        range: NSRange(location: 0, length: ns.length),
                                        withTemplate: ""
                                    ).replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
                                }
                                return rCopy
                            }
                            return pCopy
                        }
                        return .richText(id: segId, paragraphs: updatedParas)
                    }
                }
            }

            let saved = try repo.saveNote(note)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(saved) { "Note \(saved.id.uuidString) tags: \(saved.tags.joined(separator: ", "))" }

        case "lock":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["password"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note lock <id> --password <pw>")
            }
            guard let password = parsed.values["password"], !password.isEmpty else {
                throw CLIError.usage("Missing --password <pw>.")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            if !repo.cryptoService.hasMasterPassword() {
                try repo.cryptoService.setMasterPassword(password, hint: nil)
            }
            let locked = try repo.lockNote(id: id, password: password)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(locked) { "Locked note \(locked.id.uuidString)" }

        case "unlock":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["password"], boolFlags: ["remove"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note unlock <id> --password <pw> [--remove]")
            }
            guard let password = parsed.values["password"], !password.isEmpty else {
                throw CLIError.usage("Missing --password <pw>.")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            let note: Note
            if parsed.flags.contains("remove") {
                note = try repo.removeLock(id: id, password: password)
                ctx.notifyMutation(entity: "note")
            } else {
                note = try repo.unlockNote(id: id, password: password)
            }
            ctx.emitSuccess(note) {
                "Unlocked note \(note.id.uuidString) (isLocked=\(note.isLocked)):\n\(note.plainText)"
            }

        case "versions":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["snapshot"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note versions <id> [--snapshot <reason>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            if let reason = parsed.values["snapshot"] {
                let created = try repo.createVersionSnapshot(for: id, reason: reason)
                ctx.notifyMutation(entity: "note_version")
                ctx.emitSuccess(created) { "Created snapshot \(created.id.uuidString) (\(created.reason))" }
                return
            }
            let versions = try repo.fetchVersions(for: id)
            ctx.emitSuccess(versions) {
                if versions.isEmpty { return "No saved versions for note \(id.uuidString)." }
                return versions.map { v in
                    "\(v.id.uuidString)\t\(v.createdAt)\t\(v.reason)\t\(v.title)"
                }.joined(separator: "\n")
            }

        case "restore-version":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest)
            guard let vidRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note restore-version <versionId>")
            }
            let vid = try CLIContext.parseUUID(vidRaw, label: "version")
            guard let version = try repo.fetchVersion(id: vid) else {
                throw CLIError.notFound("Note version not found: \(vid.uuidString)")
            }
            let restored = try repo.restoreVersion(version)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(restored) { "Restored note \(restored.id.uuidString) from version \(vid.uuidString)." }

        case "export-all":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out"])
            guard parsed.positionals.isEmpty, let path = parsed.values["out"], !path.isEmpty else {
                throw CLIError.usage("Usage: aexus note export-all --out <directory>")
            }
            let destination = DatabaseManager.resolveEnvironmentPath(path, isDirectory: true)
            let exported = try io.exportLibraryMarkdown(
                notes: repo.fetchAllNotes(),
                folders: repo.fetchAllFolders(),
                to: destination
            )
            ctx.emitSuccess(BulkExportResult(directory: destination.path, exported: exported.count, files: exported.map(\.path))) {
                "Exported \(exported.count) note(s) to \(destination.path)."
            }

        case "export":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["out", "format"])
            guard let idRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note export <id> [--format md|text|html|json] [--out <path>]")
            }
            let id = try CLIContext.parseUUID(idRaw, label: "note")
            guard let note = try repo.fetchNote(id: id) else {
                throw CLIError.notFound("Note not found: \(id.uuidString)")
            }
            let fmt = (parsed.values["format"] ?? ctx.parsed.format?.rawValue ?? "md").lowercased()
            let content: String
            switch fmt {
            case "md", "markdown":
                content = io.exportMarkdown(note)
            case "text", "txt":
                content = io.exportPlainText(note)
            case "html":
                content = io.exportHTML(note)
            case "json":
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                enc.dateEncodingStrategy = .iso8601
                content = String(data: try enc.encode(note), encoding: .utf8) ?? "{}"
            default:
                throw CLIError.usage("Unsupported note export format '\(fmt)'. Expected: md, text, html, json.")
            }
            try CLIContext.writeOutputIfNeeded(content, outPath: parsed.values["out"])
            ctx.emitRawOrJSON(raw: content, jsonPayload: ["noteId": note.id.uuidString, "format": fmt, "content": content])

        case "import":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(rest, valueOptions: ["folder"])
            guard let pathRaw = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus note import <path> [--folder <id>]")
            }
            let folderId = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let url = DatabaseManager.resolveEnvironmentPath(pathRaw, isDirectory: false)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
                throw CLIError.notFound("Import path not found: \(url.path)")
            }
            if isDir.boolValue {
                let stats = try io.importDirectory(at: url, into: repo, parentFolderId: folderId)
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(["foldersCreated": stats.foldersCreated, "notesImported": stats.notesImported]) {
                    "Imported \(stats.notesImported) note(s) across \(stats.foldersCreated) folder(s)."
                }
            } else {
                let imported = try io.importFile(at: url)
                let note = try repo.createNote(inFolder: folderId, title: imported.title, document: imported.document)
                ctx.notifyMutation(entity: "note")
                ctx.emitSuccess(note) { "Imported note \(note.id.uuidString)\t\(note.title)" }
            }

        default:
            throw CLIError.usage("Unknown note action '\(action)'. Run 'aexus note --help'.")
        }
    }

    private static func filterList<T: CLINoteListMetadata>(
        _ notes: [T], flags: Set<String>, rawTag: String?
    ) -> [T] {
        var filtered = notes
        if flags.contains("pinned") { filtered = filtered.filter(\.isPinned) }
        if flags.contains("quick-note") { filtered = filtered.filter(\.isQuickNote) }
        if let tag = rawTag?.trimmingCharacters(
            in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)
        ), !tag.isEmpty {
            filtered = filtered.filter {
                $0.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
        }
        return filtered
    }

    private static func listText<T: CLINoteListMetadata>(_ notes: [T]) -> String {
        if notes.isEmpty { return "No notes." }
        return notes.map { note in
            let flags = [
                note.isPinned ? "PIN" : nil,
                note.isLocked ? "LOCK" : nil,
                note.isDeleted ? "DEL" : nil
            ].compactMap { $0 }.joined(separator: ",")
            let flagStr = flags.isEmpty ? "" : " [\(flags)]"
            let title = note.title.isEmpty ? "Untitled" : note.title
            return "\(note.id.uuidString)\t\(title)\(flagStr)\tfolder:\(note.folderId.uuidString)"
        }.joined(separator: "\n")
    }

    private struct BulkExportResult: Encodable {
        let directory: String
        let exported: Int
        let files: [String]
    }

    private struct DocumentInput: Decodable {
        private enum CodingKeys: String, CodingKey { case document }
        let document: NoteDocument

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            document = try container.contains(.document)
                ? container.decode(NoteDocument.self, forKey: .document)
                : NoteDocument(from: decoder)
        }
    }

    private static func readStructuredInput<T: Decodable>(_ type: T.Type, path: String) throws -> T {
        let json = try CLIContext.readTextInput(filePath: path)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: Data(json.utf8))
        } catch {
            throw CLIError.usage("Invalid structured note JSON: \(error)")
        }
    }
}
