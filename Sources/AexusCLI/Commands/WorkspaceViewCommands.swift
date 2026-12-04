import Foundation
import AexusCore

enum WorkspaceViewCommands {
    private struct ViewEdits: Decodable {
        let filterGroup: FilterGroup?
        let sortRules: [SortRule]?
        let groupBy: GroupBySpec?
        let showCompleted: Bool?

        func apply(to tab: inout SavedDatabaseViewTab) {
            if let filterGroup { tab.filterGroup = filterGroup }
            if let sortRules { tab.sortRules = sortRules }
            if let groupBy { tab.groupBy = groupBy }
            if let showCompleted { tab.showCompleted = showCompleted }
        }
    }

    private struct GroupOutput: Encodable {
        let key: String
        let title: String
        let isCollapsed: Bool
        let items: [WorkspaceItem]

        init(_ group: DatabaseItemGroup) {
            key = group.key
            title = group.title
            isCollapsed = group.isCollapsed
            items = group.items
        }
    }

    static func run(
        _ action: String, args: [String], repository: WorkspaceRepository, ctx: CLIContext
    ) throws {
        let valueOptions: Set<String>
        switch action {
        case "db-view": valueOptions = ["view", "file"]
        case "db-view-items": valueOptions = ["view"]
        default: valueOptions = []
        }
        let parsed = try CLIArgumentParser.parseSubcommandArgs(args, valueOptions: valueOptions)
        guard let input = parsed.positionals.first else {
            throw CLIError.usage("Usage: aexus workspace \(action) <dbId> [options]. Run 'aexus workspace --help'.")
        }
        let id = try CLIContext.parseUUID(input, label: "database")
        guard let database = try repository.fetchDatabase(id: id) else {
            throw CLIError.notFound("Workspace database not found: \(id.uuidString)")
        }
        var config = try repository.fetchAdvancedConfig(databaseId: id)
        config.ensureViewTabs(for: database)

        if action == "db-views" {
            ctx.emitSuccess(config.viewTabs) {
                config.viewTabs.map { tab in
                    "\(tab.id.uuidString)\t\(tab.name)\t\(tab.viewType.rawValue)\(tab.id == config.activeViewTabId ? "\tactive" : "")"
                }.joined(separator: "\n")
            }
            return
        }
        let index = try resolveTabIndex(parsed.values["view"], in: config)
        var tab = config.viewTabs[index]
        if action == "db-view-items" {
            config.activateViewTab(tab)
            let items = try repository.fetchItems(databaseId: id)
            let targets = Set(config.relations.map(\.targetDatabaseId)).subtracting([id])
            var itemsByDatabase = [id: items]
            var databases = [id: database]
            for target in targets {
                if let related = try repository.fetchDatabase(id: target) {
                    databases[target] = related
                    itemsByDatabase[target] = try repository.fetchItems(databaseId: target)
                }
            }
            let queried = DatabaseV2QueryEngine.queryItems(
                items: items, database: database, config: config, showCompleted: tab.showCompleted,
                allDatabasesById: databases, allItemsByDatabase: itemsByDatabase
            )
            let groups = DatabaseV2QueryEngine.groupItems(queried, spec: tab.groupBy, database: database).map(GroupOutput.init)
            ctx.emitSuccess(groups) {
                groups.map { group in
                    let rows = group.items.map { "\($0.id.uuidString)\t\($0.title)" }.joined(separator: "\n")
                    return rows.isEmpty ? group.title : "\(group.title)\n\(rows)"
                }.joined(separator: "\n")
            }
            return
        }
        if let file = parsed.values["file"] {
            let text = try CLIContext.readTextInput(filePath: file)
            let edits: ViewEdits
            do {
                edits = try JSONDecoder().decode(ViewEdits.self, from: Data(text.utf8))
            } catch {
                throw CLIError.usage("Invalid saved view JSON: \(error.localizedDescription)")
            }
            guard edits.filterGroup != nil || edits.sortRules != nil || edits.groupBy != nil || edits.showCompleted != nil else {
                throw CLIError.usage("Supply filterGroup, sortRules, groupBy, or showCompleted in the JSON.")
            }
            edits.apply(to: &tab)
            config.viewTabs[index] = tab
            if tab.id == config.activeViewTabId { config.activateViewTab(tab) }
            try repository.saveAdvancedConfig(config, forDatabase: id)
            ctx.notifyMutation(entity: "workspace_database")
        }
        ctx.emitSuccess(tab) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(tab), let json = String(data: data, encoding: .utf8) { return json }
            return tab.name
        }
    }

    private static func resolveTabIndex(_ selector: String?, in config: DatabaseAdvancedConfig) throws -> Int {
        guard let selector else {
            return config.viewTabs.firstIndex(where: { $0.id == config.activeViewTabId }) ?? 0
        }
        if let id = UUID(uuidString: selector), let index = config.viewTabs.firstIndex(where: { $0.id == id }) {
            return index
        }
        let matches = config.viewTabs.indices.filter { config.viewTabs[$0].name.caseInsensitiveCompare(selector) == .orderedSame }
        if matches.count == 1, let match = matches.first { return match }
        if matches.isEmpty, let index = config.viewTabs.firstIndex(where: { $0.viewType.rawValue.caseInsensitiveCompare(selector) == .orderedSame }) {
            return index
        }
        throw CLIError.usage("Use a unique saved view name, type, or ID for '\(selector)'. Run 'aexus workspace db-views <dbId>'.")
    }
}
