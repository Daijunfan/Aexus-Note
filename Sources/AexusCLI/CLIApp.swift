import Foundation
import AexusCore

enum CLIExitCode: Int32 { case success = 0, runtimeError = 1, usageError = 2, notFound = 3 }

struct CLIError: Error, Sendable {
    let code: String, message: String, exitCode: CLIExitCode, details: AnyEncodable?
    init(code: String, message: String, exitCode: CLIExitCode, details: AnyEncodable? = nil) {
        self.code = code; self.message = message; self.exitCode = exitCode; self.details = details
    }
    static func usage(_ m: String, code: String = "usage_error", details: AnyEncodable? = nil) -> CLIError { .init(code: code, message: m, exitCode: .usageError, details: details) }
    static func notFound(_ m: String, code: String = "not_found") -> CLIError { .init(code: code, message: m, exitCode: .notFound) }
    static func runtime(_ m: String, code: String = "runtime_error") -> CLIError { .init(code: code, message: m, exitCode: .runtimeError) }
}

struct AnyEncodable: Encodable {
    private let encodeImpl: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { self.encodeImpl = { try value.encode(to: $0) } }
    func encode(to encoder: Encoder) throws { try encodeImpl(encoder) }
}

struct CLIJSONErrorPayload: Encodable { let code: String, message: String, details: AnyEncodable? }
struct CLIJSONEnvelope: Encodable { let ok: Bool, data: AnyEncodable?, error: CLIJSONErrorPayload? }

enum CLIOutputFormat: String, CaseIterable {
    case text, json, dsl, md, svg, xml, tsv, csv, html
    private static let map: [String: CLIOutputFormat] = [
        "text": .text, "txt": .text, "json": .json, "dsl": .dsl, "md": .md, "markdown": .md,
        "svg": .svg, "xml": .xml, "drawio": .xml, "tsv": .tsv, "csv": .csv, "html": .html
    ]
    static func parse(_ raw: String) -> CLIOutputFormat? { map[raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] }
}

struct ParsedArguments {
    var dbPath: String?, attachmentsDir: String?, json = false, quiet = false, format: CLIOutputFormat?, help = false, tokens: [String] = []
}

enum CLIArgumentParser {
    static func parseGlobalAndTokens(_ rawArgs: [String]) throws -> ParsedArguments {
        var parsed = ParsedArguments(), seenCmd = false, i = 0
        func nextVal(_ msg: String) throws -> String {
            guard i + 1 < rawArgs.count else { throw CLIError.usage(msg) }
            i += 2; return rawArgs[i - 1]
        }
        while i < rawArgs.count {
            let arg = rawArgs[i]
            if arg == "--" { parsed.tokens.append(contentsOf: rawArgs[(i + 1)...]); break }
            switch arg {
            case "--db": parsed.dbPath = try nextVal("Missing path after --db.")
            case "--attachments": parsed.attachmentsDir = try nextVal("Missing directory after --attachments.")
            case "--json": parsed.json = true; i += 1
            case "--quiet", "-q": parsed.quiet = true; i += 1
            case "--format" where !seenCmd, "-f" where !seenCmd:
                let rawFmt = try nextVal("Missing format after \(arg).")
                guard let fmt = CLIOutputFormat.parse(rawFmt) else {
                    throw CLIError.usage("Unsupported --format '\(rawFmt)'. Expected: text, json, dsl, md, svg, xml.")
                }
                parsed.format = fmt; if fmt == .json { parsed.json = true }
            case "--help", "-h": parsed.help = true; i += 1
            default:
                if arg.hasPrefix("--db=") { parsed.dbPath = String(arg.dropFirst(5)) }
                else if arg.hasPrefix("--attachments=") { parsed.attachmentsDir = String(arg.dropFirst(14)) }
                else if !seenCmd && arg.hasPrefix("--format=") {
                    let rawFmt = String(arg.dropFirst(9))
                    guard let fmt = CLIOutputFormat.parse(rawFmt) else { throw CLIError.usage("Unsupported --format '\(rawFmt)'.") }
                    parsed.format = fmt; if fmt == .json { parsed.json = true }
                } else {
                    if !arg.hasPrefix("-") { seenCmd = true }
                    parsed.tokens.append(arg)
                }
                i += 1
            }
        }
        return parsed
    }

    static func parseSubcommandArgs(
        _ tokens: [String], valueOptions: Set<String> = [], multiValueOptions: Set<String> = [], boolFlags: Set<String> = []
    ) throws -> (positionals: [String], values: [String: String], multiValues: [String: [String]], flags: Set<String>) {
        var positionals: [String] = [], values: [String: String] = [:], multiValues: [String: [String]] = [:], flags = Set<String>(), i = 0
        while i < tokens.count {
            let tok = tokens[i]
            if tok == "--" { positionals.append(contentsOf: tokens[(i + 1)...]); break }
            if tok.hasPrefix("--") {
                let rawKey = String(tok.dropFirst(2))
                if let eqIdx = rawKey.firstIndex(of: "=") {
                    let key = String(rawKey[..<eqIdx]), val = String(rawKey[rawKey.index(after: eqIdx)...])
                    if valueOptions.contains(key) { values[key] = val }
                    else if multiValueOptions.contains(key) { multiValues[key, default: []].append(val) }
                    else { throw CLIError.usage("Unknown option '--\(key)'.") }
                    i += 1
                } else if valueOptions.contains(rawKey) || multiValueOptions.contains(rawKey) {
                    guard i + 1 < tokens.count else { throw CLIError.usage("Missing value for '--\(rawKey)'.") }
                    if valueOptions.contains(rawKey) { values[rawKey] = tokens[i + 1] } else { multiValues[rawKey, default: []].append(tokens[i + 1]) }
                    i += 2
                } else if boolFlags.contains(rawKey) { flags.insert(rawKey); i += 1 }
                else { throw CLIError.usage("Unknown option '--\(rawKey)'.") }
            } else if tok == "-f" && valueOptions.contains("format") {
                guard i + 1 < tokens.count else { throw CLIError.usage("Missing value for '-f'.") }
                values["format"] = tokens[i + 1]; i += 2
            } else if tok.hasPrefix("-") && tok.count > 1 && tok != "-" {
                throw CLIError.usage("Unknown flag '\(tok)'.")
            } else { positionals.append(tok); i += 1 }
        }
        return (positionals, values, multiValues, flags)
    }
}

final class CLIContext {
    let parsed: ParsedArguments, databaseURL: URL, attachmentsBaseURL: URL, attachmentsRootURL: URL?
    private var openedDB: DatabaseManager?, openedAttachmentStore: AttachmentStore?

    init(parsed: ParsedArguments) {
        self.parsed = parsed
        let dbFlag = parsed.dbPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let dbFlag, !dbFlag.isEmpty {
            databaseURL = DatabaseManager.resolveEnvironmentPath(dbFlag, isDirectory: false)
            attachmentsBaseURL = databaseURL.deletingLastPathComponent()
        } else {
            databaseURL = DatabaseManager.defaultDatabaseURL()
            attachmentsBaseURL = AttachmentStore.defaultBaseURL()
        }
        let attFlag = parsed.attachmentsDir?.trimmingCharacters(in: .whitespacesAndNewlines)
        attachmentsRootURL = (attFlag.map { !$0.isEmpty } == true)
            ? DatabaseManager.resolveEnvironmentPath(attFlag!, isDirectory: true)
            : AttachmentStore.defaultAttachmentsRootURL()
    }

    func openDatabase() throws -> DatabaseManager {
        if let openedDB { return openedDB }
        let db = try DatabaseManager(databaseURL: databaseURL); openedDB = db; return db
    }
    func attachmentStore() -> AttachmentStore {
        if let openedAttachmentStore { return openedAttachmentStore }
        let store = AttachmentStore(baseURL: attachmentsBaseURL, attachmentsRootURL: attachmentsRootURL)
        openedAttachmentStore = store; return store
    }
    func noteRepository() throws -> NoteRepository { NoteRepository(database: try openDatabase(), attachmentStore: attachmentStore()) }
    func crossLinkRepository() throws -> CrossLinkRepository { CrossLinkRepository(database: try openDatabase()) }
    func workspaceRepository() throws -> WorkspaceRepository { WorkspaceRepository(database: try openDatabase()) }
    func blockPageRepository() throws -> BlockPageRepository { BlockPageRepository(database: try openDatabase()) }
    func mindMapRepository() throws -> MindMapRepository { MindMapRepository(database: try openDatabase()) }
    func drawioRepository() throws -> DrawioRepository { DrawioRepository(database: try openDatabase()) }
    func notifyMutation(entity: String) { DatabaseSyncCoordinator.shared.postMutation(dbPath: databaseURL.path, entity: entity) }

    private static let encodeErrorJSON = "{\"ok\":false,\"data\":null,\"error\":{\"code\":\"encode_error\",\"message\":\"Failed to encode JSON output.\"}}"
    private static func makeJSONEncoder() -> JSONEncoder {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601; return enc
    }

    func emitSuccess<T: Encodable>(_ payload: T, text: () -> String) {
        if parsed.json { emitJSON(CLIJSONEnvelope(ok: true, data: AnyEncodable(payload), error: nil)) }
        else if !parsed.quiet { let s = text(); if !s.isEmpty { print(s) } }
    }
    func emitRawOrJSON<T: Encodable>(raw: String, jsonPayload: T) {
        if parsed.json { emitJSON(CLIJSONEnvelope(ok: true, data: AnyEncodable(jsonPayload), error: nil)) }
        else if !parsed.quiet { print(raw, terminator: raw.hasSuffix("\n") ? "" : "\n") }
    }
    func emitJSONRepresentation<T: Encodable>(_ payload: T) throws {
        let enc = Self.makeJSONEncoder()
        let data = parsed.json ? try enc.encode(CLIJSONEnvelope(ok: true, data: AnyEncodable(payload), error: nil)) : try enc.encode(payload)
        if parsed.json { print(String(data: data, encoding: .utf8) ?? Self.encodeErrorJSON) }
        else if !parsed.quiet { let s = String(data: data, encoding: .utf8) ?? "{}"; print(s, terminator: s.hasSuffix("\n") ? "" : "\n") }
    }
    func emitError(_ err: CLIError) {
        if parsed.json { emitJSON(CLIJSONEnvelope(ok: false, data: nil, error: CLIJSONErrorPayload(code: err.code, message: err.message, details: err.details))) }
        else { fputs("error [\(err.code)]: \(err.message)\n", stderr) }
    }
    private func emitJSON(_ envelope: CLIJSONEnvelope) {
        if let data = try? Self.makeJSONEncoder().encode(envelope), let str = String(data: data, encoding: .utf8) { print(str) }
        else { print(Self.encodeErrorJSON) }
    }

    static func parseUUID(_ raw: String, label: String = "ID") throws -> UUID {
        guard let uuid = UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw CLIError.usage("Invalid \(label) UUID '\(raw)'.") }
        return uuid
    }
    static func readTextInput(filePath: String?, inline: String? = nil) throws -> String {
        if let filePath {
            if filePath == "-" {
                guard let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) else { throw CLIError.usage("Standard input is not valid UTF-8.") }
                return text
            }
            let url = DatabaseManager.resolveEnvironmentPath(filePath, isDirectory: false)
            do { return try String(contentsOf: url, encoding: .utf8) }
            catch { throw CLIError.runtime("Failed to read file '\(filePath)': \(error.localizedDescription)") }
        }
        if let inline { return inline }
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

@main
struct AexusCLIMain {
    static func main() async {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let parsed: ParsedArguments
        do { parsed = try CLIArgumentParser.parseGlobalAndTokens(rawArgs) }
        catch let err as CLIError { CLIContext(parsed: ParsedArguments(json: rawArgs.contains("--json"))).emitError(err); exit(err.exitCode.rawValue) }
        catch { fputs("error: \(error.localizedDescription)\n", stderr); exit(CLIExitCode.usageError.rawValue) }
        let ctx = CLIContext(parsed: parsed)
        do { try await dispatch(ctx: ctx); exit(CLIExitCode.success.rawValue) }
        catch { let cliErr = mapError(error); ctx.emitError(cliErr); exit(cliErr.exitCode.rawValue) }
    }

    private static func mapError(_ error: Error) -> CLIError {
        if let err = error as? CLIError { return err }
        if let e = error as? RepositoryError {
            switch e {
            case .folderNotFound, .noteNotFound: return .notFound(e.localizedDescription)
            case .folderCycleDetected, .cannotDeleteDefaultFolder, .lockedNoteRequiresPassword, .invalidOperation: return .usage(e.localizedDescription)
            case .corruptedDocument: return .runtime(e.localizedDescription)
            }
        }
        if let e = error as? WorkspaceRepositoryError {
            switch e {
            case .databaseNotFound, .itemNotFound, .columnNotFound, .subtaskNotFound: return .notFound(e.localizedDescription)
            case .invalidData: return .usage(e.localizedDescription)
            }
        }
        if let e = error as? BlockPageRepositoryError {
            switch e {
            case .pageNotFound, .syncedSourceNotFound: return .notFound(e.localizedDescription)
            case .cyclicParentHierarchy, .invalidSyncedSelection: return .usage(e.localizedDescription)
            }
        }
        return (error is CrossLinkRepositoryError || error is CryptoError) ? .usage(error.localizedDescription) : .runtime(error.localizedDescription)
    }

    static func dispatch(ctx: CLIContext) async throws {
        let tokens = ctx.parsed.tokens
        guard let first = tokens.first else { printRootHelp(ctx: ctx); return }
        let cmd = first.lowercased(), rest = Array(tokens.dropFirst())
        if ctx.parsed.help && rest.isEmpty, let h = helpText(forCommand: cmd) { print(h); return }
        switch cmd {
        case "help":
            if let t = rest.first?.lowercased(), let sub = helpText(forCommand: t) { print(sub) } else { printRootHelp(ctx: ctx) }
        case "status": if ctx.parsed.help { print(CoreCommands.statusHelp); return }; try CoreCommands.runStatus(args: rest, ctx: ctx)
        case "doctor": if ctx.parsed.help { print(CoreCommands.doctorHelp); return }; try CoreCommands.runDoctor(args: rest, ctx: ctx)
        case "note": try NoteCommands.run(args: rest, ctx: ctx)
        case "pages": try PageTreeCommands.run(args: rest, ctx: ctx)
        case "folder": try CoreCommands.runFolder(args: rest, ctx: ctx)
        case "tag": try CoreCommands.runTag(args: rest, ctx: ctx)
        case "smart-folder": try UtilityCommands.runSmartFolder(args: rest, ctx: ctx)
        case "attachment": try await UtilityCommands.runAttachment(args: rest, ctx: ctx)
        case "trash": try UtilityCommands.runTrash(args: rest, ctx: ctx)
        case "template": try UtilityCommands.runTemplate(args: rest, ctx: ctx)
        case "settings": try UtilityCommands.runSettings(args: rest, ctx: ctx)
        case "search": if ctx.parsed.help { print(CoreCommands.searchHelp); return }; try CoreCommands.runSearch(args: rest, ctx: ctx)
        case "canvas": try CanvasCommands.run(args: rest, ctx: ctx)
        case "workspace": try WorkspaceAndLinkCommands.runWorkspace(args: rest, ctx: ctx)
        case "link": try WorkspaceAndLinkCommands.runLink(args: rest, ctx: ctx)
        case "backup": try CoreCommands.runBackup(args: rest, ctx: ctx)
        case "gui": try CoreCommands.runGUI(args: rest, ctx: ctx)
        default: throw CLIError.usage("Unknown command '\(first)'. Run 'aexus --help' for usage.")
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
          workspace              Manage Notion-style block pages and Kanban/Table databases
          link                   Manage note_links and entity_cross_links + graph topology
          backup                 Create, restore, and inspect .aexusbackup bundles
          gui                    Open, focus, or live-reload /Applications/Aexus-Note.app
        """
        if ctx.parsed.json { ctx.emitSuccess(["usage": help]) { help } } else { print(help) }
    }

    static func helpText(forCommand cmd: String) -> String? {
        ["status": CoreCommands.statusHelp, "doctor": CoreCommands.doctorHelp, "folder": CoreCommands.folderHelp,
         "tag": CoreCommands.tagHelp, "smart-folder": UtilityCommands.smartFolderHelp,
         "attachment": UtilityCommands.attachmentHelp, "trash": UtilityCommands.trashHelp,
         "template": UtilityCommands.templateHelp, "settings": UtilityCommands.settingsHelp,
         "search": CoreCommands.searchHelp, "backup": CoreCommands.backupHelp, "gui": CoreCommands.guiHelp,
         "note": NoteCommands.rootHelp, "pages": PageTreeCommands.rootHelp, "canvas": CanvasCommands.rootHelp,
         "workspace": WorkspaceAndLinkCommands.workspaceHelp, "link": WorkspaceAndLinkCommands.linkHelp][cmd]
    }
}
