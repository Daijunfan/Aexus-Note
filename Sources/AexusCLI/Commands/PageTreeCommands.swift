import Foundation
import AexusCore

enum PageTreeCommands {
    static let rootHelp = """
    USAGE:
      aexus pages tree [--folder <id>] [--trash]
      aexus pages create <notes|notion> [--title <title>] [--body <markdown>] [--folder <id> | --parent <kind:id>]
      aexus pages duplicate <kind:id>       Copy a page and all its Notes and Block Page descendants
      aexus pages move <kind:id> (--folder <id> | --parent <kind:id> | --before <kind:id> | --after <kind:id>)
      aexus pages trash <kind:id>
      aexus pages restore <kind:id>

    PAGE REFERENCES:
      notes:<UUID> or notion:<UUID>
    """

    static func run(args: [String], ctx: CLIContext) throws {
        if ctx.parsed.help { print(rootHelp); return }
        guard let action = args.first else { throw CLIError.usage(rootHelp) }
        let repository = PageTreeRepository(notes: try ctx.noteRepository())
        let options = Array(args.dropFirst())

        switch action {
        case "tree":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(options, valueOptions: ["folder"], boolFlags: ["trash"])
            let folder = try parsed.values["folder"].map { try CLIContext.parseUUID($0, label: "folder") }
            let entries = try repository.fetchEntries(deleted: parsed.flags.contains("trash"), folderId: folder)
            ctx.emitSuccess(entries) {
                guard !entries.isEmpty else { return "No pages." }
                let children = Dictionary(grouping: entries, by: \.parent)
                var lines: [String] = []
                func append(_ entry: PageTreeEntry, depth: Int) {
                    let title = entry.title.isEmpty ? "Untitled" : entry.title
                    lines.append("\(String(repeating: "  ", count: depth))\(key(entry.reference))\t\(title)")
                    children[entry.reference, default: []].forEach { append($0, depth: depth + 1) }
                }
                children[nil, default: []].forEach { append($0, depth: 0) }
                return lines.joined(separator: "\n")
            }
        case "create":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(options, valueOptions: ["title", "body", "folder", "parent"])
            guard let input = parsed.positionals.first, let kind = PageTreeKind(rawValue: input.lowercased()) else {
                throw CLIError.usage("Choose 'notes' or 'notion'. Run 'aexus pages --help'.")
            }
            let reference = try repository.create(
                kind: kind, title: parsed.values["title"] ?? "", body: parsed.values["body"], in: destination(parsed.values)
            )
            ctx.notifyMutation(entity: "page_tree")
            ctx.emitSuccess(reference) { key(reference) }
        case "duplicate":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(options)
            guard parsed.positionals.count == 1, let input = parsed.positionals.first else {
                throw CLIError.usage("Usage: aexus pages duplicate <notes:UUID|notion:UUID>.")
            }
            let copy = try repository.duplicateSubtree(parseReference(input))
            ctx.notifyMutation(entity: "page_tree")
            ctx.notifyMutation(entity: "workspace_database")
            ctx.emitSuccess(copy) { key(copy) }
        case "move", "trash", "restore":
            let parsed = try CLIArgumentParser.parseSubcommandArgs(
                options, valueOptions: action == "move" ? ["folder", "parent", "before", "after"] : []
            )
            guard let input = parsed.positionals.first else { throw CLIError.usage(rootHelp) }
            let reference = try parseReference(input)
            switch action {
            case "move":
                guard parsed.values.count == 1 else {
                    throw CLIError.usage("Choose one destination: --folder, --parent, --before, or --after.")
                }
                if let before = parsed.values["before"] {
                    try repository.move(reference, beside: parseReference(before), position: .before)
                } else if let after = parsed.values["after"] {
                    try repository.move(reference, beside: parseReference(after), position: .after)
                } else if let target = try destination(parsed.values) {
                    try repository.move(reference, to: target)
                }
            case "trash":
                try repository.trash(reference)
            default:
                try repository.restore(reference)
            }
            ctx.notifyMutation(entity: "page_tree")
            ctx.emitSuccess(reference) { key(reference) }
        default:
            throw CLIError.usage(rootHelp)
        }
    }

    private static func destination(_ options: [String: String]) throws -> PageTreeDestination? {
        if let parent = options["parent"] {
            guard options["folder"] == nil else { throw CLIError.usage("Choose either --folder or --parent.") }
            return .page(try parseReference(parent))
        }
        if let folder = options["folder"] { return .folder(try CLIContext.parseUUID(folder, label: "folder")) }
        return nil
    }

    static func parseReference(_ input: String) throws -> PageTreeReference {
        let parts = input.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let kind = PageTreeKind(rawValue: String(parts[0]).lowercased()) else {
            throw CLIError.usage("Use a page reference in the form notes:<UUID> or notion:<UUID>.")
        }
        return .init(kind: kind, id: try CLIContext.parseUUID(String(parts[1]), label: "page"))
    }

    static func key(_ reference: PageTreeReference) -> String {
        "\(reference.kind.rawValue):\(reference.id.uuidString)"
    }
}
