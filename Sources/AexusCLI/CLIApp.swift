import Foundation
import AexusCore

// MARK: - Exit Codes & Structured Errors

enum CLIExitCode: Int32 {
    case success = 0
    case runtimeError = 1
    case usageError = 2
    case notFound = 3
}

struct CLIError: Error, Sendable {
    let code: String
    let message: String
    let exitCode: CLIExitCode
    let details: AnyEncodable?

    init(
        code: String,
        message: String,
        exitCode: CLIExitCode,
        details: AnyEncodable? = nil
    ) {
        self.code = code
        self.message = message
        self.exitCode = exitCode
        self.details = details
    }

    static func usage(_ message: String, code: String = "usage_error", details: AnyEncodable? = nil) -> CLIError {
        CLIError(code: code, message: message, exitCode: .usageError, details: details)
    }

    static func notFound(_ message: String, code: String = "not_found") -> CLIError {
        CLIError(code: code, message: message, exitCode: .notFound)
    }

    static func runtime(_ message: String, code: String = "runtime_error") -> CLIError {
        CLIError(code: code, message: message, exitCode: .runtimeError)
    }
}

// MARK: - Type-Erased Encodable & JSON Envelope

struct AnyEncodable: Encodable {
    private let encodeImpl: (Encoder) throws -> Void

    init<T: Encodable>(_ value: T) {
        self.encodeImpl = { encoder in
            try value.encode(to: encoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        try encodeImpl(encoder)
    }
}

struct CLIJSONErrorPayload: Encodable {
    let code: String
    let message: String
    let details: AnyEncodable?
}

struct CLIJSONEnvelope: Encodable {
    let ok: Bool
    let data: AnyEncodable?
    let error: CLIJSONErrorPayload?
}

enum CLIOutputFormat: String, CaseIterable {
    case text
    case json
    case dsl
    case md
    case svg
    case xml
    case tsv
    case csv
    case html

    static func parse(_ raw: String) -> CLIOutputFormat? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "text", "txt": return .text
        case "json": return .json
        case "dsl": return .dsl
        case "md", "markdown": return .md
        case "svg": return .svg
        case "xml", "drawio": return .xml
        case "tsv": return .tsv
        case "csv": return .csv
        case "html": return .html
        default: return nil
        }
    }
}

// MARK: - Parsed Invocation & Global Flags

struct ParsedArguments {
    var dbPath: String?
    var attachmentsDir: String?
    var json: Bool = false
    var quiet: Bool = false
    var format: CLIOutputFormat?
    var help: Bool = false
    var tokens: [String] = []
}

enum CLIArgumentParser {
    static func parseGlobalAndTokens(_ rawArgs: [String]) throws -> ParsedArguments {
        var parsed = ParsedArguments()
        var seenCommandToken = false
        var i = 0
        while i < rawArgs.count {
            let arg = rawArgs[i]
            if arg == "--" {
                parsed.tokens.append(contentsOf: rawArgs[(i + 1)...])
                break
            }
            switch arg {
            case "--db":
                guard i + 1 < rawArgs.count else {
                    throw CLIError.usage("Missing path after --db.")
                }
                parsed.dbPath = rawArgs[i + 1]
                i += 2
            case "--attachments":
                guard i + 1 < rawArgs.count else {
                    throw CLIError.usage("Missing directory after --attachments.")
                }
                parsed.attachmentsDir = rawArgs[i + 1]
                i += 2
            case "--json":
                parsed.json = true
                i += 1
            case "--quiet", "-q":
                parsed.quiet = true
                i += 1
            case "--format" where !seenCommandToken, "-f" where !seenCommandToken:
                guard i + 1 < rawArgs.count else {
                    throw CLIError.usage("Missing format after \(arg).")
                }
                guard let fmt = CLIOutputFormat.parse(rawArgs[i + 1]) else {
                    throw CLIError.usage("Unsupported --format '\(rawArgs[i + 1])'. Expected: text, json, dsl, md, svg, xml.")
                }
                parsed.format = fmt
                if fmt == .json {
                    parsed.json = true
                }
                i += 2
            case "--help", "-h":
                parsed.help = true
                i += 1
            default:
                if arg.hasPrefix("--db=") {
                    parsed.dbPath = String(arg.dropFirst("--db=".count))
                    i += 1
                } else if arg.hasPrefix("--attachments=") {
                    parsed.attachmentsDir = String(arg.dropFirst("--attachments=".count))
                    i += 1
                } else if !seenCommandToken && arg.hasPrefix("--format=") {
                    let rawFmt = String(arg.dropFirst("--format=".count))
                    guard let fmt = CLIOutputFormat.parse(rawFmt) else {
                        throw CLIError.usage("Unsupported --format '\(rawFmt)'.")
                    }
                    parsed.format = fmt
                    if fmt == .json { parsed.json = true }
                    i += 1
                } else {
                    if !arg.hasPrefix("-") {
                        seenCommandToken = true
                    }
                    parsed.tokens.append(arg)
                    i += 1
                }
            }
        }
        return parsed
    }

    /// Consumes flags/positionals for a leaf action cleanly.
    /// `valueOptions` lists flag names (without leading `--`) that take one value token.
    /// `multiValueOptions` lists flag names that can appear multiple times and accumulate values.
    /// `boolFlags` lists flag names that take no value (e.g. `pin`, `deleted`, `dark`, `tree`).
    static func parseSubcommandArgs(
        _ tokens: [String],
        valueOptions: Set<String> = [],
        multiValueOptions: Set<String> = [],
        boolFlags: Set<String> = []
    ) throws -> (positionals: [String], values: [String: String], multiValues: [String: [String]], flags: Set<String>) {
        var positionals: [String] = []
        var values: [String: String] = [:]
        var multiValues: [String: [String]] = [:]
        var flags = Set<String>()

        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if tok == "--" {
                positionals.append(contentsOf: tokens[(i + 1)...])
                break
            }
            if tok.hasPrefix("--") {
                let rawKey = String(tok.dropFirst(2))
                if let eqIdx = rawKey.firstIndex(of: "=") {
                    let key = String(rawKey[..<eqIdx])
                    let val = String(rawKey[rawKey.index(after: eqIdx)...])
                    if valueOptions.contains(key) {
                        values[key] = val
                    } else if multiValueOptions.contains(key) {
                        multiValues[key, default: []].append(val)
                    } else {
                        throw CLIError.usage("Unknown option '--\(key)'.")
                    }
                    i += 1
                } else if valueOptions.contains(rawKey) {
                    guard i + 1 < tokens.count else {
                        throw CLIError.usage("Missing value for '--\(rawKey)'.")
                    }
                    values[rawKey] = tokens[i + 1]
                    i += 2
                } else if multiValueOptions.contains(rawKey) {
                    guard i + 1 < tokens.count else {
                        throw CLIError.usage("Missing value for '--\(rawKey)'.")
                    }
                    multiValues[rawKey, default: []].append(tokens[i + 1])
                    i += 2
                } else if boolFlags.contains(rawKey) {
                    flags.insert(rawKey)
                    i += 1
                } else {
                    throw CLIError.usage("Unknown option '--\(rawKey)'.")
                }
            } else if tok == "-f" && valueOptions.contains("format") {
                guard i + 1 < tokens.count else {
                    throw CLIError.usage("Missing value for '-f'.")
                }
                values["format"] = tokens[i + 1]
                i += 2
            } else if tok.hasPrefix("-") && tok.count > 1 && tok != "-" {
                throw CLIError.usage("Unknown flag '\(tok)'.")
            } else {
                positionals.append(tok)
                i += 1
            }
        }
        return (positionals, values, multiValues, flags)
    }
}

// MARK: - Shared Runtime Context

final class CLIContext {
    let parsed: ParsedArguments
    let databaseURL: URL
    let attachmentsBaseURL: URL
    let attachmentsRootURL: URL?

    lazy var database: DatabaseManager = {
        fatalError("Use openDatabase()")
    }()

    private var openedDB: DatabaseManager?
    private var openedAttachmentStore: AttachmentStore?

    init(parsed: ParsedArguments) {
        self.parsed = parsed
        if let dbFlag = parsed.dbPath?.trimmingCharacters(in: .whitespacesAndNewlines), !dbFlag.isEmpty {
            self.databaseURL = DatabaseManager.resolveEnvironmentPath(dbFlag, isDirectory: false)
        } else {
            self.databaseURL = DatabaseManager.defaultDatabaseURL()
        }

        if let dbFlag = parsed.dbPath?.trimmingCharacters(in: .whitespacesAndNewlines), !dbFlag.isEmpty {
            self.attachmentsBaseURL = self.databaseURL.deletingLastPathComponent()
        } else {
            self.attachmentsBaseURL = AttachmentStore.defaultBaseURL()
        }

        if let attFlag = parsed.attachmentsDir?.trimmingCharacters(in: .whitespacesAndNewlines), !attFlag.isEmpty {
            self.attachmentsRootURL = DatabaseManager.resolveEnvironmentPath(attFlag, isDirectory: true)
        } else {
            self.attachmentsRootURL = AttachmentStore.defaultAttachmentsRootURL()
        }
    }

    func openDatabase() throws -> DatabaseManager {
        if let openedDB { return openedDB }
        let db = try DatabaseManager(databaseURL: databaseURL)
        self.openedDB = db
        return db
    }

    func attachmentStore() -> AttachmentStore {
        if let openedAttachmentStore { return openedAttachmentStore }
        let store = AttachmentStore(baseURL: attachmentsBaseURL, attachmentsRootURL: attachmentsRootURL)
        self.openedAttachmentStore = store
        return store
    }

    func noteRepository() throws -> NoteRepository {
        NoteRepository(database: try openDatabase(), attachmentStore: attachmentStore())
    }

    func crossLinkRepository() throws -> CrossLinkRepository {
        CrossLinkRepository(database: try openDatabase())
    }

    func studyRepository() throws -> StudyRepository {
        StudyRepository(database: try openDatabase())
    }

    func workspaceRepository() throws -> WorkspaceRepository {
        WorkspaceRepository(database: try openDatabase())
    }

    func blockPageRepository() throws -> BlockPageRepository {
        BlockPageRepository(database: try openDatabase())
    }

    func mindMapRepository() throws -> MindMapRepository {
        MindMapRepository(database: try openDatabase())
    }

    func drawioRepository() throws -> DrawioRepository {
        DrawioRepository(database: try openDatabase())
    }

    func notifyMutation(entity: String) {
        DatabaseSyncCoordinator.shared.postMutation(dbPath: databaseURL.path, entity: entity)
    }

    // MARK: - Output Helpers

    func emitSuccess<T: Encodable>(_ payload: T, text: () -> String) {
        if parsed.json {
            emitJSON(CLIJSONEnvelope(ok: true, data: AnyEncodable(payload), error: nil))
        } else if !parsed.quiet {
            let rendered = text()
            if !rendered.isEmpty {
                print(rendered)
            }
        }
    }

    func emitRawOrJSON<T: Encodable>(raw: String, jsonPayload: T) {
        if parsed.json {
            emitJSON(CLIJSONEnvelope(ok: true, data: AnyEncodable(jsonPayload), error: nil))
        } else if !parsed.quiet {
            print(raw, terminator: raw.hasSuffix("\n") ? "" : "\n")
        }
    }

    /// Encodes an explicit JSON format once, with the global envelope when requested.
    func emitJSONRepresentation<T: Encodable>(_ payload: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        if parsed.json {
            data = try encoder.encode(CLIJSONEnvelope(ok: true, data: AnyEncodable(payload), error: nil))
        } else {
            data = try encoder.encode(payload)
        }

        if parsed.json {
            if let rendered = String(data: data, encoding: .utf8) {
                print(rendered)
            } else {
                print("{\"ok\":false,\"data\":null,\"error\":{\"code\":\"encode_error\",\"message\":\"Failed to encode JSON output.\"}}")
            }
        } else if !parsed.quiet {
            let rendered = String(data: data, encoding: .utf8) ?? "{}"
            print(rendered, terminator: rendered.hasSuffix("\n") ? "" : "\n")
        }
    }

    func emitError(_ err: CLIError) {
        if parsed.json {
            let env = CLIJSONEnvelope(
                ok: false,
                data: nil,
                error: CLIJSONErrorPayload(code: err.code, message: err.message, details: err.details)
            )
            emitJSON(env)
        } else {
            fputs("error [\(err.code)]: \(err.message)\n", stderr)
        }
    }

    private func emitJSON(_ envelope: CLIJSONEnvelope) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(envelope),
           let str = String(data: data, encoding: .utf8) {
            print(str)
        } else {
            print("{\"ok\":false,\"data\":null,\"error\":{\"code\":\"encode_error\",\"message\":\"Failed to encode JSON output.\"}}")
        }
    }

    // MARK: - Shared Input / Parsing Helpers

    static func parseUUID(_ raw: String, label: String = "ID") throws -> UUID {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: trimmed) else {
            throw CLIError.usage("Invalid \(label) UUID '\(raw)'.")
        }
        return uuid
    }

    static func readTextInput(filePath: String?, inline: String? = nil) throws -> String {
        if let filePath {
            if filePath == "-" {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                guard let text = String(data: data, encoding: .utf8) else {
                    throw CLIError.usage("Standard input is not valid UTF-8.")
                }
                return text
            }
            let url = DatabaseManager.resolveEnvironmentPath(filePath, isDirectory: false)
            do {
                return try String(contentsOf: url, encoding: .utf8)
            } catch {
                throw CLIError.runtime("Failed to read file '\(filePath)': \(error.localizedDescription)")
            }
        }
        if let inline {
            return inline
        }
        throw CLIError.usage("Expected input content via --file <path|-> or inline option.")
    }

    static func writeOutputIfNeeded(_ content: String, outPath: String?) throws {
        guard let outPath, !outPath.isEmpty else { return }
        let url = DatabaseManager.resolveEnvironmentPath(outPath, isDirectory: false)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    static func parseBool(_ raw: String, flag: String) throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: throw CLIError.usage("Invalid boolean '\(raw)' for --\(flag). Expected true/false.")
        }
    }
}

// MARK: - CLI Entry Point

@main
struct AexusCLIMain {
    static func main() async {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let parsed: ParsedArguments
        do {
            parsed = try CLIArgumentParser.parseGlobalAndTokens(rawArgs)
        } catch let err as CLIError {
            let fallback = CLIContext(parsed: ParsedArguments(json: rawArgs.contains("--json")))
            fallback.emitError(err)
            exit(err.exitCode.rawValue)
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(CLIExitCode.usageError.rawValue)
        }

        let ctx = CLIContext(parsed: parsed)
        do {
            try await dispatch(ctx: ctx)
            exit(CLIExitCode.success.rawValue)
        } catch let err as CLIError {
            ctx.emitError(err)
            exit(err.exitCode.rawValue)
        } catch let repoErr as RepositoryError {
            let cliErr: CLIError
            switch repoErr {
            case .folderNotFound, .noteNotFound:
                cliErr = CLIError.notFound(repoErr.localizedDescription)
            case .folderCycleDetected, .cannotDeleteDefaultFolder, .lockedNoteRequiresPassword, .invalidOperation:
                cliErr = CLIError.usage(repoErr.localizedDescription)
            case .corruptedDocument:
                cliErr = CLIError.runtime(repoErr.localizedDescription)
            }
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        } catch let wsErr as WorkspaceRepositoryError {
            let cliErr: CLIError
            switch wsErr {
            case .databaseNotFound, .itemNotFound, .columnNotFound, .subtaskNotFound:
                cliErr = CLIError.notFound(wsErr.localizedDescription)
            case .invalidData:
                cliErr = CLIError.usage(wsErr.localizedDescription)
            }
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        } catch let bpErr as BlockPageRepositoryError {
            let cliErr: CLIError
            switch bpErr {
            case .pageNotFound, .syncedSourceNotFound:
                cliErr = CLIError.notFound(bpErr.localizedDescription)
            case .cyclicParentHierarchy, .invalidSyncedSelection:
                cliErr = CLIError.usage(bpErr.localizedDescription)
            }
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        } catch let clErr as CrossLinkRepositoryError {
            let cliErr = CLIError.usage(clErr.localizedDescription)
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        } catch let cryptoErr as CryptoError {
            let cliErr = CLIError.usage(cryptoErr.localizedDescription)
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        } catch {
            let cliErr = CLIError.runtime(error.localizedDescription)
            ctx.emitError(cliErr)
            exit(cliErr.exitCode.rawValue)
        }
    }

    static func dispatch(ctx: CLIContext) async throws {
        let tokens = ctx.parsed.tokens
        if tokens.isEmpty {
            if ctx.parsed.help {
                printRootHelp(ctx: ctx)
                return
            }
            printRootHelp(ctx: ctx)
            return
        }

        let cmd = tokens[0].lowercased()
        let rest = Array(tokens.dropFirst())

        if ctx.parsed.help && rest.isEmpty {
            if let helpText = helpText(forCommand: cmd) {
                print(helpText)
                return
            }
        }

        switch cmd {
        case "help":
            if let target = rest.first?.lowercased(), let sub = helpText(forCommand: target) {
                print(sub)
            } else {
                printRootHelp(ctx: ctx)
            }
        case "status":
            if ctx.parsed.help { print(CoreCommands.statusHelp); return }
            try CoreCommands.runStatus(args: rest, ctx: ctx)
        case "doctor":
            if ctx.parsed.help { print(CoreCommands.doctorHelp); return }
            try CoreCommands.runDoctor(args: rest, ctx: ctx)
        case "note":
            try NoteCommands.run(args: rest, ctx: ctx)
        case "pages":
            try PageTreeCommands.run(args: rest, ctx: ctx)
        case "folder":
            try CoreCommands.runFolder(args: rest, ctx: ctx)
        case "tag":
            try CoreCommands.runTag(args: rest, ctx: ctx)
        case "smart-folder":
            try UtilityCommands.runSmartFolder(args: rest, ctx: ctx)
        case "attachment":
            try await UtilityCommands.runAttachment(args: rest, ctx: ctx)
        case "trash":
            try UtilityCommands.runTrash(args: rest, ctx: ctx)
        case "template":
            try UtilityCommands.runTemplate(args: rest, ctx: ctx)
        case "settings":
            try UtilityCommands.runSettings(args: rest, ctx: ctx)
        case "search":
            if ctx.parsed.help { print(CoreCommands.searchHelp); return }
            try CoreCommands.runSearch(args: rest, ctx: ctx)
        case "canvas":
            try CanvasCommands.run(args: rest, ctx: ctx)
        case "study":
            try StudyCommands.run(args: rest, ctx: ctx)
        case "workspace":
            try WorkspaceAndLinkCommands.runWorkspace(args: rest, ctx: ctx)
        case "link":
            try WorkspaceAndLinkCommands.runLink(args: rest, ctx: ctx)
        case "backup":
            try CoreCommands.runBackup(args: rest, ctx: ctx)
        case "gui":
            try CoreCommands.runGUI(args: rest, ctx: ctx)
        default:
            throw CLIError.usage("Unknown command '\(tokens[0])'. Run 'aexus --help' for usage.")
        }
    }

    static func printRootHelp(ctx: CLIContext) {
        let help = """
        aexus — Aexus-Note CLI (Schema v\(DatabaseManager.currentSchemaVersion) WAL)

        USAGE:
          aexus [global-options] <command> [subcommand] [options]

        GLOBAL OPTIONS:
          --db <path>            Override SQLite DB path (env: AEXUS_DB_PATH)
          --attachments <dir>    Override attachments directory (env: AEXUS_ATTACHMENTS_DIR)
          --json                 Emit structured JSON envelope {"ok":...,"data":...,"error":...}
          --format <fmt>         Output format: text | json | dsl | md | svg | xml | tsv | csv | html
          --quiet, -q            Suppress non-error text output
          --help, -h             Show help for root or any command/subcommand

        COMMANDS:
          status                 Database schema version, WAL state, and entity counts
          doctor                 Verify SQLite integrity, WAL, attachments, and cross-links
          note                   Manage notes (list, get, create, update, delete, restore, purge,
                                 move, pin, tag, lock, unlock, duplicate, versions, export, export-all, import)
          pages                  Browse and organize Notes and Notion in the same page tree
          folder                 Manage folders (list, create, rename, sort, move, delete)
          tag                    Manage tags (list, notes, rename, delete)
          smart-folder           Save, edit and run rule-based note filters
          attachment             Filter, preview and trace attachments to source notes
          trash                  List, restore or permanently delete Notes and Notion pages
          template               Preview, save and use note templates
          settings               Read and update application preferences
          search                 Full-text FTS5 + multi-entity search across all workspaces
          canvas                 Manage MindMaps, Draw.io diagrams, and AexusCanvasDSL
                                 (list, get, create, update, delete, convert, export, import,
                                  render, diff, validate, template, dsl)
          study                  Manage Study Studio docs, excerpts, flashcards, and FSRS review
          workspace              Manage Notion-style block pages and Kanban/Table databases
          link                   Manage note_links and entity_cross_links + graph topology
          backup                 Create, restore, and inspect .aexusbackup bundles
          gui                    Open, focus, or live-reload /Applications/Aexus-Note.app
        """
        if ctx.parsed.json {
            ctx.emitSuccess(["usage": help]) { help }
        } else {
            print(help)
        }
    }

    static func helpText(forCommand cmd: String) -> String? {
        switch cmd {
        case "status": return CoreCommands.statusHelp
        case "doctor": return CoreCommands.doctorHelp
        case "folder": return CoreCommands.folderHelp
        case "tag": return CoreCommands.tagHelp
        case "smart-folder": return UtilityCommands.smartFolderHelp
        case "attachment": return UtilityCommands.attachmentHelp
        case "trash": return UtilityCommands.trashHelp
        case "template": return UtilityCommands.templateHelp
        case "settings": return UtilityCommands.settingsHelp
        case "search": return CoreCommands.searchHelp
        case "backup": return CoreCommands.backupHelp
        case "gui": return CoreCommands.guiHelp
        case "note": return NoteCommands.rootHelp
        case "pages": return PageTreeCommands.rootHelp
        case "canvas": return CanvasCommands.rootHelp
        case "study": return StudyCommands.rootHelp
        case "workspace": return WorkspaceAndLinkCommands.workspaceHelp
        case "link": return WorkspaceAndLinkCommands.linkHelp
        default: return nil
        }
    }
}
