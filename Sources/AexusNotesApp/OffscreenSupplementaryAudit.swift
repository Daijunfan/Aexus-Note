#if DEBUG
import AppKit
import CryptoKit
import Foundation
import PDFKit
import SwiftUI
import AexusCore
import AexusStudy
import AexusWorkspace

/// Manager-only candidate: install unchanged in the saved original and current trees.
/// Uses the existing fixture recorder, production views and strict 2x PDF renderer.
/// Record once with the ORIGINAL implementation; replay the immutable inputs in both trees.
@MainActor
enum OffscreenSupplementaryAudit {
    static let suite = "study-workspace"
    static let sceneCount = 7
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

    /// seedRoot must be a new isolated directory. The caller owns cleanup AFTER
    /// OffscreenAuditFixtureReplay.finish has released its retained AppState.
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

        // The same real four-page PDF and excerpt tree used by the existing
        // commercial/bilingual audits; no synthetic replacement PDF or screenshot.
        app.studyStore.bootstrapIfNeeded()
        guard let document = app.studyStore.documents.first(where: { $0.format == .pdf }),
              document.pageCount == 4,
              !app.studyStore.excerpts.isEmpty,
              let pdf = PDFDocument(url: document.fileURL),
              pdf.pageCount == 4 else {
            throw Failure("Expected the existing four-page Study sample and excerpt tree")
        }
        app.openStudyStudio(documentId: document.id)
        // Seed creation order differs from the repository's sibling-sort order.
        // Start the recorded scene from the real reload path used during replay.
        app.studyStore.reloadActiveDocumentDetails()
        let study = app.studyStore
        study.layoutMode = .split
        study.splitLeftRatio = 0.50
        study.isInspectorVisible = false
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
        capture("supplement_01_study_pdf_split.png")
        study.layoutMode = .readerOnly
        study.compactShowsReader = true
        capture("supplement_02_study_pdf_reader.png")
        study.showMindMapOnly()
        capture("supplement_03_study_board.png")

        // Reuse the actual repository/store contracts and the Engineering fixture
        // vocabulary from WorkspaceRepositoryTests, plus its existing Ship v2 row.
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
            ("supplement_04_database_table.png", .table),
            ("supplement_05_database_board.png", .board),
            ("supplement_06_database_gallery.png", .gallery),
            ("supplement_07_database_list.png", .list)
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

    /// Extend the existing dictionary-based manifest without altering old manifests.
    static func stateJSON(_ app: AppState) throws -> String? {
        var state: State
        switch app.sidebarStore.centerMode {
        case .databaseStudio:
            let store = app.workspaceStore
            guard let database = store.selectedDatabase else { throw Failure("Missing selected database") }
            let controller = DatabaseV2Controller.shared(for: store)
            let config = controller.config(for: database)
            state = State(surface: "database")
            state.strings["database"] = database.id.uuidString
            state.strings["view"] = config.activeViewType.rawValue
            state.strings["tab"] = config.activeViewTabId?.uuidString
            state.strings["query"] = controller.searchQueryByDatabaseId[database.id] ?? ""
            state.lists["rows"] = controller.queriedItems(for: database).map { $0.id.uuidString }
            guard state.lists["rows"]?.isEmpty == false else { throw Failure("Empty database scene") }
        case .studyStudio:
            let store = app.studyStore
            guard let document = store.activeDocument, document.format == .pdf,
                  !store.excerpts.isEmpty else { throw Failure("Missing PDF/excerpt inputs") }
            guard !store.isExportSheetPresented, !store.isWebImportSheetPresented,
                  !store.isImportingWebDocument else { throw Failure("Unexpected Study sheet/import state") }
            let reader = store.readerController
            state = State(surface: "study")
            state.strings = [
                "document": document.id.uuidString,
                "pdfSHA256": digest(try Data(contentsOf: document.fileURL)),
                "layout": store.layoutMode.rawValue,
                "pane": store.rightPaneMode.rawValue,
                "reader.layout": reader.pageLayout.rawValue,
                "reader.mode": reader.interactionMode.rawValue,
                "reader.annotation": reader.activeAnnotationStyle.rawValue,
                "reader.highlight": reader.activeHighlightColorHex,
                "reader.drawer": reader.activeDrawerTab.rawValue,
                "reader.query": reader.searchQuery
            ]
            state.strings["excerpt"] = store.selectedExcerptId?.uuidString
            state.strings["color"] = store.activeColorFilter
            state.strings["tag"] = store.activeTagFilter
            state.numbers = [
                "pages": Double(document.pageCount),
                "document.page": Double(document.currentPage),
                "document.progress": document.readingProgress,
                "ratio": store.splitLeftRatio,
                "board.zoom": Double(store.boardZoomScale),
                "reader.page": Double(reader.currentPageIndex),
                "reader.pages": Double(reader.totalPageCount),
                "reader.progress": reader.readingProgress,
                "reader.zoom": Double(reader.zoomScale),
                "reader.rotation": Double(reader.pageRotationDegrees),
                "reader.comparePage": Double(reader.comparePageIndex)
            ]
            state.flags = [
                "compactReader": store.compactShowsReader,
                "inspector": store.isInspectorVisible,
                "reviewAll": store.reviewScopeAllDocuments,
                "reader.drawer": reader.isDrawerVisible,
                "reader.search": reader.isSearchBarVisible,
                "reader.compare": reader.isCompareSplitVisible,
                "reader.highlights": reader.showHighlights,
                "reader.margins": reader.showMarginNotes,
                "reader.autoExcerpt": reader.isAutoExcerptEnabled,
                "reader.originalWeb": reader.useOriginalWebLayout,
                "reader.paperOverride": reader.hasExplicitPaperToneOverride
            ]
            state.lists = [
                "excerpts": store.excerpts.map { $0.id.uuidString },
                "selected": store.multiSelectedExcerptIds.map(\.uuidString).sorted()
            ]
        default:
            return nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(state), as: UTF8.self)
    }

    /// Invoke after the existing restoreState finishes its app.reloadAll().
    /// Persistence, PDF bytes and selected row order are checked, not repaired.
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
        func number(_ key: String) throws -> Double {
            guard let value = state.numbers[key], value.isFinite else {
                throw Failure("Missing/nonfinite supplementary number \(key)")
            }
            return value
        }
        func flag(_ key: String) throws -> Bool {
            guard let value = state.flags[key] else { throw Failure("Missing supplementary flag \(key)") }
            return value
        }
        func assign<T: RawRepresentable>(_ key: String, to value: inout T) throws where T.RawValue == String {
            guard let decoded = T(rawValue: try required(key)) else { throw Failure("Unknown enum value for \(key)") }
            value = decoded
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
        case "study":
            let store = app.studyStore
            guard let documentID = try id("document") else { throw Failure("Missing Study document ID") }
            store.bootstrapIfNeeded()
            store.selectDocument(documentID)
            store.reloadActiveDocumentDetails()
            guard let document = store.activeDocument else { throw Failure("No restored active Study document") }
            let expectedPages = try number("pages")
            let expectedPage = try number("document.page")
            let expectedProgress = try number("document.progress")
            let expectedHash = try required("pdfSHA256")
            let actualHash = digest(try Data(contentsOf: document.fileURL))
            let actualExcerpts = store.excerpts.map { $0.id.uuidString }
            guard document.id == documentID, document.format == .pdf,
                  Double(document.pageCount) == expectedPages,
                  Double(document.currentPage) == expectedPage,
                  abs(document.readingProgress - expectedProgress) < 0.000000001,
                  actualHash == expectedHash,
                  actualExcerpts == state.lists["excerpts"] else {
                let details: [String: Any] = [
                    "id": document.id.uuidString, "expectedID": documentID.uuidString,
                    "format": document.format.rawValue,
                    "pages": document.pageCount, "expectedPages": expectedPages,
                    "page": document.currentPage, "expectedPage": expectedPage,
                    "progress": document.readingProgress, "expectedProgress": expectedProgress,
                    "pdfHash": actualHash, "expectedPDFHash": expectedHash,
                    "excerpts": actualExcerpts, "expectedExcerpts": state.lists["excerpts"] ?? []
                ]
                let data = try JSONSerialization.data(withJSONObject: details, options: [.sortedKeys])
                throw Failure("Study fixture mismatch: " + String(decoding: data, as: UTF8.self))
            }
            try assign("layout", to: &store.layoutMode)
            try assign("pane", to: &store.rightPaneMode)
            store.splitLeftRatio = try number("ratio")
            store.boardZoomScale = CGFloat(try number("board.zoom"))
            store.compactShowsReader = try flag("compactReader")
            store.isInspectorVisible = try flag("inspector")
            store.reviewScopeAllDocuments = try flag("reviewAll")
            store.selectedExcerptId = try id("excerpt")
            store.multiSelectedExcerptIds = Set(try (state.lists["selected"] ?? []).map { raw in
                guard let value = UUID(uuidString: raw) else { throw Failure("Malformed selected excerpt UUID") }
                return value
            })
            store.activeColorFilter = state.strings["color"]
            store.activeTagFilter = state.strings["tag"]
            store.pendingReaderJump = nil
            store.recentExcerptFlyBurst = nil
            store.statusMessage = nil
            let reader = store.readerController
            try assign("reader.layout", to: &reader.pageLayout)
            try assign("reader.mode", to: &reader.interactionMode)
            try assign("reader.annotation", to: &reader.activeAnnotationStyle)
            try assign("reader.drawer", to: &reader.activeDrawerTab)
            reader.activeHighlightColorHex = try required("reader.highlight")
            reader.searchQuery = try required("reader.query")
            reader.currentPageIndex = Int(try number("reader.page"))
            reader.totalPageCount = Int(try number("reader.pages"))
            reader.readingProgress = try number("reader.progress")
            reader.zoomScale = CGFloat(try number("reader.zoom"))
            reader.pageRotationDegrees = Int(try number("reader.rotation"))
            reader.comparePageIndex = Int(try number("reader.comparePage"))
            reader.isDrawerVisible = try flag("reader.drawer")
            reader.isSearchBarVisible = try flag("reader.search")
            reader.isCompareSplitVisible = try flag("reader.compare")
            reader.showHighlights = try flag("reader.highlights")
            reader.showMarginNotes = try flag("reader.margins")
            reader.isAutoExcerptEnabled = try flag("reader.autoExcerpt")
            reader.useOriginalWebLayout = try flag("reader.originalWeb")
            reader.hasExplicitPaperToneOverride = try flag("reader.paperOverride")
        default:
            throw Failure("Unknown supplementary surface \(state.surface)")
        }
    }

    /// Called from the existing bounded 45-second readiness loop before rasterizing.
    /// Rejects a loading/empty PDF surface even when its blank pixels look stable.
    static func isReady(app: AppState, host: NSView) throws -> Bool {
        switch app.sidebarStore.centerMode {
        case .databaseStudio:
            guard let database = app.workspaceStore.selectedDatabase else { return false }
            return !DatabaseV2Controller.shared(for: app.workspaceStore).queriedItems(for: database).isEmpty
        case .studyStudio:
            let store = app.studyStore
            guard let document = store.activeDocument, document.format == .pdf,
                  !store.excerpts.isEmpty,
                  let repository = store.repository,
                  let saved = try repository.fetchDocument(id: document.id) else { return false }
            // Wait for the production debounced reading-position write before VACUUM.
            guard saved.currentPage == document.currentPage,
                  abs(saved.readingProgress - document.readingProgress) < 0.000000001 else { return false }
            if store.layoutMode == .boardOnly { return true }
            let views = visiblePDFViews(host)
            guard !views.isEmpty,
                  let sourcePDF = PDFDocument(url: document.fileURL),
                  sourcePDF.pageCount == document.pageCount,
                  let sourceText = sourcePDF.page(at: 0)?.string,
                  sourceText.count > 100 else { return false }
            return views.allSatisfy { view in
                guard let live = view.document, live.pageCount == sourcePDF.pageCount,
                      live.page(at: 0)?.string == sourceText,
                      !view.visiblePages.isEmpty else { return false }
                return view.visiblePages.contains { page in
                    let rectangle = view.convert(page.bounds(for: .mediaBox), from: page)
                    return !rectangle.isEmpty && rectangle.intersects(view.bounds)
                }
            }
        default:
            return true
        }
    }

    private static func visiblePDFViews(_ root: NSView) -> [PDFView] {
        guard !root.isHiddenOrHasHiddenAncestor else { return [] }
        if let pdf = root as? PDFView {
            return pdf.bounds.width > 12 && pdf.bounds.height > 12 ? [pdf] : []
        }
        return root.subviews.flatMap(visiblePDFViews)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
