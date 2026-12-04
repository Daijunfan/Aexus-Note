import Foundation
import AVFoundation
import AexusCore

enum UtilityCommands {
    static let smartFolderHelp = """
    USAGE:
      aexus smart-folder list
      aexus smart-folder notes <id>
      aexus smart-folder create --name <name> [--mode all|any] [--icon <symbol>] --rule <kind=value>…
      aexus smart-folder update <id> [--name <name>] [--mode all|any] [--icon <symbol>] [--rule <kind=value>…]
      aexus smart-folder delete <id>
    RULES:
      tag, text, created-days, edited-days, checklist (any|hasUnchecked|allChecked),
      attachment (any|image|pdf|audio|sketch|file), folder (UUID), pinned, locked, quick-note, links (true|false)
    """

    static let attachmentHelp = """
    USAGE:
      aexus attachment list [--kind image|pdf|audio|sketch|file] [--note <id>] [--query <text>]
      aexus attachment preview <id> [--out <path>]
      aexus attachment source <id> [--anchor]
      aexus attachment add <note-id> <file> [--kind <kind>]
      aexus attachment add <note-id> <audio-file> [--native-audio] [--transcript <text>]
      aexus attachment reindex <id>
      aexus attachment reindex --missing [--note <id>]
      aexus attachment delete <id>

    Import and reindex process image and sketch OCR and selectable PDF text.
    Use --native-audio or --transcript to add an audio file as a native recording block.
    """

    static let trashHelp = """
    USAGE:
      aexus trash list [--kind notes|notion]
      aexus trash restore <notes:UUID|notion:UUID>
      aexus trash delete <notes:UUID|notion:UUID>
    """

    static let templateHelp = """
    USAGE:
      aexus template list [--kind built-in|custom] [--query <text>]
      aexus template preview <id>
      aexus template use <id> [--folder <id>]
      aexus template save <note-id> --name <name> [--icon <symbol>] [--description <description>]
      aexus template delete <id>
    """

    static let settingsHelp = """
    USAGE:
      aexus settings get
      aexus settings set <key> <value>
    KEYS:
      appearance, accentColorHex, defaultSort, sortDirection, groupByDate, newNoteStartsWith,
      defaultFontSize, zoomScale, sortCheckedItemsToBottom, enableMarkdownShortcuts,
      enableMathNotes, showWordCountBar, useBiometricsForLockedNotes, autoLockMinutes,
      taskCompletionGraceDelay
    """

    static func runSmartFolder(args: [String], ctx: CLIContext) throws {
        if ctx.parsed.help { print(smartFolderHelp); return }
        guard let action = args.first else { throw CLIError.usage(smartFolderHelp) }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(
            Array(args.dropFirst()), valueOptions: ["name", "mode", "icon"], multiValueOptions: ["rule"]
        )
        let repo = try ctx.noteRepository()
        let folders = try repo.fetchAllSmartFolders()
        let existing: SmartFolder?
        if ["notes", "update", "delete"].contains(action) {
            let id = try requiredID(parsed.positionals, help: smartFolderHelp)
            guard let folder = folders.first(where: { $0.id == id }) else {
                throw CLIError.notFound("Smart folder \(id) not found.")
            }
            existing = folder
        } else {
            existing = nil
        }

        switch action {
        case "list":
            ctx.emitSuccess(folders) { folders.map { "\($0.id)\t\($0.name)" }.joined(separator: "\n") }
        case "notes":
            guard let existing else { return }
            let matching = try SmartFolderEvaluator.evaluate(existing, notes: repo.fetchAllNotes(), attachments: repo.fetchAllAttachments())
            ctx.emitSuccess(matching) { matching.map { "\($0.id)\t\($0.title)" }.joined(separator: "\n") }
        case "create", "update":
            var folder = existing ?? SmartFolder(name: "")
            if let name = parsed.values["name"] { folder.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let icon = parsed.values["icon"] { folder.icon = icon }
            if let mode = parsed.values["mode"] { folder.matchMode = try choice(mode, label: "mode") }
            if let rules = parsed.multiValues["rule"] { folder.rules = try rules.map(parseRule) }
            guard !folder.name.isEmpty, !folder.rules.isEmpty else {
                throw CLIError.usage("Provide a name and at least one rule.")
            }
            folder.updatedAt = Date()
            try repo.saveSmartFolder(folder)
            ctx.notifyMutation(entity: "smart_folder")
            ctx.emitSuccess(folder) { "\(folder.id)\t\(folder.name)" }
        case "delete":
            guard let existing else { return }
            try repo.deleteSmartFolder(id: existing.id)
            ctx.notifyMutation(entity: "smart_folder")
            ctx.emitSuccess(existing) { "Deleted \(existing.name)." }
        default:
            throw CLIError.usage(smartFolderHelp)
        }
    }

    private static func parseRule(_ input: String) throws -> SmartFolderRule {
        let parts = input.split(separator: "=", maxSplits: 1)
        guard parts.count == 2 else { throw CLIError.usage("Write a rule as kind=value.") }
        let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw CLIError.usage("Provide a rule value.") }
        let key = String(parts[0])
        switch key {
        case "tag":
            let tag = value.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
            guard !tag.isEmpty else { throw CLIError.usage("Provide a tag name.") }
            return .tag(tag)
        case "text": return .textContains(value)
        case "created-days", "edited-days":
            guard let days = Int(value), days > 0 else { throw CLIError.usage("Use a positive number of days.") }
            return key == "created-days" ? .createdWithinDays(days) : .editedWithinDays(days)
        case "checklist": return .checklist(try choice(value, label: key))
        case "attachment": return .hasAttachments(value == "any" ? nil : try choice(value, label: key))
        case "folder": return .inFolder(try CLIContext.parseUUID(value, label: key))
        case "pinned": return .isPinned(try CLIContext.parseBool(value, flag: key))
        case "locked": return .isLocked(try CLIContext.parseBool(value, flag: key))
        case "quick-note": return .isQuickNote(try CLIContext.parseBool(value, flag: key))
        case "links": return .hasLinks(try CLIContext.parseBool(value, flag: key))
        default: throw CLIError.usage("Unknown rule '\(key)'. Run 'aexus smart-folder --help'.")
        }
    }

    static func runAttachment(args: [String], ctx: CLIContext) async throws {
        if ctx.parsed.help { print(attachmentHelp); return }
        guard let action = args.first else { throw CLIError.usage(attachmentHelp) }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(
            Array(args.dropFirst()),
            valueOptions: ["kind", "note", "query", "out", "transcript"], boolFlags: ["missing", "native-audio", "anchor"]
        )
        let repo = try ctx.noteRepository()
        let store = ctx.attachmentStore()
        if action == "add" {
            let noteId = try requiredID(parsed.positionals, help: attachmentHelp)
            guard let path = parsed.positionals.dropFirst().first else { throw CLIError.usage(attachmentHelp) }
            guard var note = try repo.fetchNote(id: noteId), !note.isDeleted, !note.isLocked else {
                throw CLIError.notFound("Active, unlocked note \(noteId) not found.")
            }
            let kind: AttachmentKind? = try parsed.values["kind"].map { try choice($0, label: "kind") }
            let source = DatabaseManager.resolveEnvironmentPath(path, isDirectory: false)
            var attachment = try store.importFile(from: source, noteId: noteId, kind: kind)
            do {
                let transcript = parsed.values["transcript"]
                let segment: DocumentSegment
                if parsed.flags.contains("native-audio") || transcript != nil {
                    guard attachment.kind == .audio else {
                        throw CLIError.usage("--native-audio and --transcript require an audio file.")
                    }
                    let audioFile = try AVAudioFile(forReading: store.fileURL(for: attachment))
                    let duration = Double(audioFile.length) / audioFile.fileFormat.sampleRate
                    guard duration.isFinite, duration > 0 else {
                        throw CLIError.usage("The audio file has no readable duration.")
                    }
                    segment = .audio(id: UUID(), attachmentId: attachment.id, duration: duration, transcript: transcript)
                } else {
                    segment = .attachment(id: UUID(), attachmentId: attachment.id, displaySize: .large)
                }
                try repo.saveAttachment(attachment)
                note.document.segments.append(segment)
                _ = try repo.saveNote(note)
            } catch {
                try? repo.deleteAttachment(id: attachment.id)
                try? store.deleteAttachmentFile(attachment)
                throw error
            }
            defer { ctx.notifyMutation(entity: "note") }
            attachment.ocrText = try await OCRService().indexAttachment(attachment, in: repo)
            ctx.emitSuccess(attachment) { "\(attachment.id)\t\(attachment.filename)" }
            return
        }

        let notes = Dictionary(uniqueKeysWithValues: try repo.fetchAllNotes().filter { !$0.isLocked }.map { ($0.id, $0) })
        let attachments = try repo.fetchAllAttachments().filter { notes[$0.noteId] != nil }
        if action == "list" {
            let kind: AttachmentKind? = try parsed.values["kind"].map { try choice($0, label: "kind") }
            let noteId = try parsed.values["note"].map { try CLIContext.parseUUID($0, label: "note") }
            let query = parsed.values["query"] ?? ""
            let matching = attachments.filter {
                (kind == nil || $0.kind == kind) && (noteId == nil || $0.noteId == noteId)
                    && $0.matchesSearch(query, noteTitle: notes[$0.noteId]?.title)
            }
            ctx.emitSuccess(matching) { matching.map { "\($0.id)\t\($0.kind.rawValue)\t\($0.filename)" }.joined(separator: "\n") }
            return
        }

        if action == "reindex" {
            let targets: [Attachment]
            if parsed.flags.contains("missing") {
                guard parsed.positionals.isEmpty else { throw CLIError.usage("Choose an attachment ID or --missing.") }
                let noteId = try parsed.values["note"].map { try CLIContext.parseUUID($0, label: "note") }
                targets = attachments.filter {
                    ($0.ocrText?.isEmpty != false) && (noteId == nil || $0.noteId == noteId)
                        && [.image, .sketch, .pdf].contains($0.kind)
                }
            } else {
                let id = try requiredID(parsed.positionals, help: attachmentHelp)
                guard let attachment = attachments.first(where: { $0.id == id }) else {
                    throw CLIError.notFound("Attachment \(id) not found.")
                }
                targets = [attachment]
            }
            let ocr = OCRService()
            var indexed: [UUID] = []
            defer {
                if !indexed.isEmpty { ctx.notifyMutation(entity: "note") }
            }
            for attachment in targets {
                if try await ocr.indexAttachment(attachment, in: repo) != nil {
                    indexed.append(attachment.id)
                }
            }
            ctx.emitSuccess(AttachmentReindexResult(examined: targets.count, indexed: indexed)) {
                "Indexed text from \(indexed.count) of \(targets.count) attachment(s)."
            }
            return
        }

        let id = try requiredID(parsed.positionals, help: attachmentHelp)
        guard let attachment = attachments.first(where: { $0.id == id }), var note = notes[attachment.noteId] else {
            throw CLIError.notFound("Attachment \(id) not found.")
        }
        switch action {
        case "preview":
            var url = try store.validatedFileURL(relativePath: attachment.relativePath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw CLIError.notFound("File is missing for \(attachment.filename).") }
            if let out = parsed.values["out"] {
                url = DatabaseManager.resolveEnvironmentPath(out, isDirectory: false)
                try store.readData(for: attachment).write(to: url, options: .atomic)
            }
            ctx.emitSuccess(["path": url.path, "filename": attachment.filename]) { url.path }
        case "source":
            if parsed.flags.contains("anchor") {
                let segmentId = note.document.segmentId(forAttachment: attachment.id)
                let uri = AexusEntityURI(kind: .note, entityId: note.id, subId: segmentId?.uuidString, title: note.title)
                ctx.emitSuccess(AttachmentSourceAnchor(
                    noteId: note.id, attachmentId: attachment.id, segmentId: segmentId, uri: uri.urlString
                )) {
                    "\(note.id)\t\(segmentId?.uuidString ?? "No editor segment")"
                }
            } else {
                ctx.emitSuccess(note) { "\(note.id)\t\(note.title)" }
            }
        case "delete":
            note.document.removeAttachmentReferences(to: attachment.id)
            _ = try repo.saveNote(note)
            try repo.deleteAttachment(id: attachment.id)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(attachment) { "Deleted \(attachment.filename)." }
        default:
            throw CLIError.usage(attachmentHelp)
        }
    }

    private struct AttachmentReindexResult: Encodable {
        let examined: Int
        let indexed: [UUID]
    }

    private struct AttachmentSourceAnchor: Encodable {
        let noteId: UUID
        let attachmentId: UUID
        let segmentId: UUID?
        let uri: String
    }

    static func runTrash(args: [String], ctx: CLIContext) throws {
        if ctx.parsed.help { print(trashHelp); return }
        guard let action = args.first else { throw CLIError.usage(trashHelp) }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(Array(args.dropFirst()), valueOptions: ["kind"])
        let repo = try ctx.noteRepository()
        let tree = PageTreeRepository(notes: repo)
        let deleted = try tree.fetchEntries(deleted: true)
        if action == "list" {
            let kind: PageTreeKind? = try parsed.values["kind"].map { try choice($0, label: "kind") }
            let pages = deleted.filter { kind == nil || $0.kind == kind }
            ctx.emitSuccess(pages) { pages.map { "\(PageTreeCommands.key($0.reference))\t\($0.title)" }.joined(separator: "\n") }
            return
        }
        guard let raw = parsed.positionals.first else { throw CLIError.usage(trashHelp) }
        let reference = try PageTreeCommands.parseReference(raw)
        guard deleted.contains(where: { $0.reference == reference }) else { throw CLIError.notFound("Deleted page \(raw) not found.") }
        switch action {
        case "restore":
            try tree.restore(reference)
        case "delete":
            switch reference.kind {
            case .notes: try repo.permanentlyDeleteNote(id: reference.id)
            case .notion: try ctx.blockPageRepository().permanentlyDeletePage(id: reference.id)
            }
        default:
            throw CLIError.usage(trashHelp)
        }
        ctx.notifyMutation(entity: "page_tree")
        ctx.emitSuccess(reference) { PageTreeCommands.key(reference) }
    }

    static func runTemplate(args: [String], ctx: CLIContext) throws {
        if ctx.parsed.help { print(templateHelp); return }
        guard let action = args.first else { throw CLIError.usage(templateHelp) }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(
            Array(args.dropFirst()), valueOptions: ["kind", "query", "folder", "name", "icon", "description"]
        )
        let repo = try ctx.noteRepository()
        let templates = try repo.fetchAllTemplates()
        if action == "list" {
            let kind = parsed.values["kind"]
            guard kind == nil || kind == "built-in" || kind == "custom" else { throw CLIError.usage("Choose 'built-in' or 'custom'.") }
            let query = parsed.values["query"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let matching = templates.filter {
                (kind == nil || $0.isBuiltIn == (kind == "built-in"))
                    && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.description.localizedCaseInsensitiveContains(query))
            }
            ctx.emitSuccess(matching) { matching.map { "\($0.id)\t\($0.name)" }.joined(separator: "\n") }
            return
        }
        let id = try requiredID(parsed.positionals, help: templateHelp)
        if action == "save" {
            let name = parsed.values["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { throw CLIError.usage("Provide --name for the template.") }
            guard let source = try repo.fetchNote(id: id), !source.isDeleted, !source.isLocked else {
                throw CLIError.notFound("Active, unlocked note \(id) not found.")
            }
            let template = NoteTemplate(
                name: name, icon: parsed.values["icon"] ?? "doc.text",
                description: parsed.values["description"] ?? "", document: source.document
            )
            let saved = try repo.saveTemplate(template)
            ctx.notifyMutation(entity: "template")
            ctx.emitSuccess(saved) { "\(saved.id)\t\(saved.name)" }
            return
        }
        guard let template = templates.first(where: { $0.id == id }) else { throw CLIError.notFound("Template \(id) not found.") }
        switch action {
        case "preview":
            let body = ImportExportService().exportMarkdown(Note(folderId: try repo.defaultNotesFolder().id, title: template.name, document: template.document))
            ctx.emitSuccess(template) { body }
        case "use":
            let folder = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let note = try repo.createNote(fromTemplate: template, inFolder: folder)
            ctx.notifyMutation(entity: "note")
            ctx.emitSuccess(note) { "\(note.id)\t\(note.title)" }
        case "delete":
            guard !template.isBuiltIn else { throw CLIError.usage("Built-in templates cannot be deleted.") }
            try repo.deleteTemplate(id: id)
            ctx.notifyMutation(entity: "template")
            ctx.emitSuccess(template) { "Deleted \(template.name)." }
        default:
            throw CLIError.usage(templateHelp)
        }
    }

    static func runSettings(args: [String], ctx: CLIContext) throws {
        if ctx.parsed.help { print(settingsHelp); return }
        let repo = try ctx.noteRepository()
        var settings = try repo.loadSettings()
        if args.count == 3, args[0] == "set" {
            let key = args[1]
            let value = args[2]
            switch key {
            case "appearance": settings.appearance = try choice(value, label: key)
            case "accentColorHex":
                let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
                guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw CLIError.usage("Use a six-digit RGB hex color.") }
                settings.accentColorHex = "#" + digits.uppercased()
            case "defaultSort": settings.defaultSort = try choice(value, label: key)
            case "sortDirection": settings.sortDirection = try choice(value, label: key)
            case "groupByDate": settings.groupByDate = try CLIContext.parseBool(value, flag: key)
            case "newNoteStartsWith": settings.newNoteStartsWith = try choice(value, label: key)
            case "defaultFontSize":
                guard let size = Double(value), (12...28).contains(size) else { throw CLIError.usage("Use a font size from 12 to 28.") }
                settings.defaultFontSize = CGFloat(size)
            case "zoomScale":
                guard let scale = Double(value), (Double(AppSettings.minZoomScale)...Double(AppSettings.maxZoomScale)).contains(scale) else {
                    throw CLIError.usage("Use a zoom scale from 0.70 to 2.00.")
                }
                settings.zoomScale = AppSettings.clampedZoomScale(CGFloat(scale))
            case "sortCheckedItemsToBottom": settings.sortCheckedItemsToBottom = try CLIContext.parseBool(value, flag: key)
            case "enableMarkdownShortcuts": settings.enableMarkdownShortcuts = try CLIContext.parseBool(value, flag: key)
            case "enableMathNotes": settings.enableMathNotes = try CLIContext.parseBool(value, flag: key)
            case "showWordCountBar": settings.showWordCountBar = try CLIContext.parseBool(value, flag: key)
            case "useBiometricsForLockedNotes": settings.useBiometricsForLockedNotes = try CLIContext.parseBool(value, flag: key)
            case "autoLockMinutes":
                guard let minutes = Int(value), minutes >= 0 else { throw CLIError.usage("Use zero or a positive number of minutes.") }
                settings.autoLockMinutes = minutes
            case "taskCompletionGraceDelay":
                guard let seconds = Double(value), seconds.isFinite, seconds >= 0 else { throw CLIError.usage("Use zero or a positive delay in seconds.") }
                settings.taskCompletionGraceDelay = seconds
            default: throw CLIError.usage(settingsHelp)
            }
            try repo.saveSettings(settings)
            ctx.notifyMutation(entity: "settings")
        } else if args != ["get"] {
            throw CLIError.usage(settingsHelp)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let readable = String(decoding: try encoder.encode(settings), as: UTF8.self)
        ctx.emitSuccess(settings) { readable }
    }

    private static func requiredID(_ args: [String], help: String) throws -> UUID {
        guard let first = args.first else { throw CLIError.usage(help) }
        return try CLIContext.parseUUID(first)
    }

    private static func choice<T: RawRepresentable & CaseIterable>(_ value: String, label: String) throws -> T where T.RawValue == String {
        if let choice = T.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame }) {
            return choice
        }
        let choices = T.allCases.map(\.rawValue).joined(separator: ", ")
        throw CLIError.usage("Invalid \(label) '\(value)'. Use \(choices).")
    }
}
