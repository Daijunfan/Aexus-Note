#if DEBUG
import AppKit
import CryptoKit
import Foundation
import SwiftUI
import AexusCore
import AexusWorkspace

/// Supplementary database fixture recorder and replayer using production views.
@MainActor
enum OffscreenSupplementaryAudit {
    static let suite = "workspace-database"
    static let sceneCount = 4
    static let stateKey = "supplementary.state.v1"

    private typealias Failure = OffscreenAuditFixtureReplay.AuditFailure

    private struct State: Codable {
        var version = 1
        var surface: String
        var strings: [String: String] = [:]
        var numbers: [String: Double] = [:]
        var flags: [String: Bool] = [:]
        var lists: [String: [String]] = [:]
    }

    static func record(output: URL, seedRoot: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: seedRoot.path) else {
            throw Failure("Supplementary seed directory already exists")
        }
        try fm.createDirectory(at: seedRoot, withIntermediateDirectories: true)
        let app = AppState(
            databaseURL: seedRoot.appendingPathComponent("audit.sqlite"),
            attachmentsBaseURL: seedRoot
        )
        guard app.startupError == nil else { throw Failure("Supplementary fixture failed to open") }
        OffscreenAuditFixtureReplay.attach(app)
        app.settings.zoomScale = 1
        app.sidebarStore.zoomScale = 1
        app.settings.appearance = .light
        app.sidebarStore.isOnboardingPresented = false
        app.toastItem = nil

        let size = CGSize(width: 1440, height: 900)
        func capture(_ name: String) {
            app.toastItem = nil
            OffscreenVisualAudit.captureRetina(
                view: MainWorkspaceView(appState: app),
                size: size, isDark: false,
                to: output.appendingPathComponent(name)
            )
        }

        let repository = app.workspaceStore.repository
        let todo = KanbanColumn(name: "To Do", sortOrder: 0, isCompletedStage: false)
        let done = KanbanColumn(name: "Done", sortOrder: 1, isCompletedStage: true)
        let database = try repository.saveDatabase(
            WorkspaceDatabase(title: "Engineering", columns: [todo, done])
        )
        _ = try repository.saveItem(WorkspaceItem(
            databaseId: database.id, title: "Build SQLite Layer",
            notes: "Include WAL and indexes", columnId: todo.id,
            sortOrder: 0, priority: .high, isFlagged: true,
            tags: ["core", "sqlite"], coverColorHex: "#007AFF"
        ))
        _ = try repository.saveItem(WorkspaceItem(
            databaseId: database.id, title: "Write Unit Tests",
            columnId: todo.id, sortOrder: 1
        ))
        _ = try repository.saveItem(WorkspaceItem(
            databaseId: database.id, title: "Ship v2",
            columnId: done.id, sortOrder: 0, isCompleted: true
        ))
        app.workspaceStore.reloadAll()
        app.openWorkspaceStudio(databaseId: database.id, viewType: .table)
        let controller = DatabaseV2Controller.shared(for: app.workspaceStore)
        let scenes: [(String, DatabaseViewTypeV2)] = [
            ("supplement_01_database_table.png", .table),
            ("supplement_02_database_board.png", .board),
            ("supplement_03_database_gallery.png", .gallery),
            ("supplement_04_database_list.png", .list)
        ]
        for (name, type) in scenes {
            controller.selectViewType(databaseId: database.id, viewType: type)
            guard controller.config(for: database).activeViewType == type,
                  controller.queriedItems(for: database).count == 3 else {
                throw Failure("Database scene did not activate the requested view with three rows")
            }
            capture(name)
        }
        app.flushPendingSaves(flushDrawioCanvas: false)
    }

    static func stateJSON(_ app: AppState) throws -> String? {
        guard app.sidebarStore.centerMode == .databaseStudio else { return nil }
        let store = app.workspaceStore
        guard let database = store.selectedDatabase else { throw Failure("Missing selected database") }
        let controller = DatabaseV2Controller.shared(for: store)
        let config = controller.config(for: database)
        var state = State(surface: "database")
        state.strings["database"] = database.id.uuidString
        state.strings["view"] = config.activeViewType.rawValue
        state.strings["tab"] = config.activeViewTabId?.uuidString
        state.strings["query"] = controller.searchQueryByDatabaseId[database.id] ?? ""
        state.lists["rows"] = controller.queriedItems(for: database).map { $0.id.uuidString }
        guard state.lists["rows"]?.isEmpty == false else { throw Failure("Empty database scene") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(state), as: UTF8.self)
    }

    static func restoreState(_ json: String?, to app: AppState) throws {
        guard let json else { return }
        let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
        guard state.version == 1 else { throw Failure("Unknown supplementary state version") }
        func required(_ key: String) throws -> String {
            guard let value = state.strings[key] else { throw Failure("Missing supplementary key \(key)") }
            return value
        }
        func id(_ key: String) throws -> UUID? {
            guard let value = state.strings[key] else { return nil }
            guard let result = UUID(uuidString: value) else { throw Failure("Malformed UUID for \(key)") }
            return result
        }

        switch state.surface {
        case "database":
            let store = app.workspaceStore
            guard let database = store.selectedDatabase,
                  database.id == (try id("database")) else { throw Failure("Database selection changed") }
            let controller = DatabaseV2Controller.shared(for: store)
            controller.reloadConfigs()
            let config = controller.config(for: database)
            guard config.activeViewType.rawValue == (try required("view")),
                  config.activeViewTabId == (try id("tab")) else {
                throw Failure("Persisted Database V2 view/tab changed")
            }
            controller.searchQueryByDatabaseId[database.id] = try required("query")
            guard controller.queriedItems(for: database).map({ $0.id.uuidString }) == state.lists["rows"] else {
                throw Failure("Database V2 row membership/order changed")
            }
        default:
            throw Failure("Unknown supplementary surface \(state.surface)")
        }
    }

    static func isReady(app: AppState, host: NSView) throws -> Bool {
        _ = host
        switch app.sidebarStore.centerMode {
        case .databaseStudio:
            guard let database = app.workspaceStore.selectedDatabase else { return false }
            return !DatabaseV2Controller.shared(for: app.workspaceStore).queriedItems(for: database).isEmpty
        default:
            return true
        }
    }
}
#endif
