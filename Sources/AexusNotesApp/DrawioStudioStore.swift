import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph

/// Dedicated `@MainActor` store orchestrating the Left-Sidebar Draw.io Studio, multi-diagram persistence,
/// 1:1 Node-to-Note lifecycle, Split Note Studio, Bi-Directional Compiler, and native `.drawio`/`.svg`/`.png` I/O.
@MainActor
public final class DrawioStudioStore: ObservableObject {
    public let repository: DrawioRepository?
    public let canvasController = DrawioCanvasController()
    public let splitEditorCommandController = EditorCommandController()
    public weak var appState: AppState?

    @Published public private(set) var diagrams: [DrawioDiagram] = []
    @Published public var padFolders: [DrawioFolder] = []
    @Published public var activeDiagramId: UUID? = nil
    @Published public private(set) var activeDiagramBindings: [DrawioNodeBinding] = []
    @Published public private(set) var allBindings: [DrawioNodeBinding] = []
    let canvasSearchIndex = CanvasSearch.DrawioIndex()

    // Split Note Studio ("左图右文" Organic Live Editor)
    @Published public var isSplitStudioVisible: Bool = false
    @Published public var followCanvasSelection: Bool = true
    @Published public var splitStudioNoteId: UUID? = nil
    public weak var splitStudioHostView: NSView? = nil

    // Floating In-Canvas Note Mini-Window (Double-Click Any Bound Node)
    @Published public var floatingNoteWindow: DrawioFloatingNoteWindowTarget? = nil
    public let floatingEditorCommandController = EditorCommandController()

    // Decoupled Pad-Owned Notes Cache (never written to `notes` table)
    @Published public var detachedNotesCache: [UUID: DrawioDetachedNote] = [:]
    var pendingDetachedSaveTasks: [UUID: Task<Void, Never>] = [:]
    var dirtyDetachedNoteIds: Set<UUID> = []

    /// Returns the non-deleted `Note` for `id`, filtering out soft-deleted Recently Deleted notes.
    public func activeNote(for id: UUID) -> Note? {
        guard let appState,
              let note = appState.cachedNoteBody(for: id)
                ?? noteOverlayProjection.cachedNote(using: appState, id: id),
              !note.isDeleted else { return nil }
        return note
    }

    public func containsActiveNote(id: UUID) -> Bool {
        if isDetachedPadNote(id) { return true }
        guard let summary = appState?.referenceNoteSummary(for: id) else { return false }
        return !summary.isDeleted
    }

    /// Bindings on the active diagram whose target `Note` still exists and is NOT in Recently Deleted.
    public var liveActiveDiagramBindings: [DrawioNodeBinding] {
        activeDiagramBindings.filter { binding in
            guard let appState else { return true }
            guard let summary = appState.referenceNoteSummary(for: binding.noteId) else { return false }
            return !summary.isDeleted
        }
    }

    /// Unified non-deleted note resolution for Split Note Studio, Fusion Toolbar, and Menu Commands.
    public var resolvedEffectiveSplitNoteId: UUID? {
        func valid(_ id: UUID?) -> UUID? {
            guard let id, containsActiveNote(id: id) else { return nil }
            return id
        }
        if followCanvasSelection, let sel = valid(canvasController.selectedNoteId) {
            return sel
        }
        return valid(splitStudioNoteId)
            ?? valid(canvasController.selectedNoteId)
            ?? liveActiveDiagramBindings.first?.noteId
            ?? valid(appState?.selectedNoteId)
    }

    /// Returns `true` when the key window's `firstResponder` resides inside the right-hand Split Note Studio pane.
    public var isResponderInsideSplitStudio: Bool {
        guard isSplitStudioVisible,
              let host = splitStudioHostView,
              !host.isHiddenOrHasHiddenAncestor,
              let win = host.window,
              let responder = win.firstResponder else {
            return false
        }
        if let tv = responder as? NSTextView, tv.isFieldEditor, let delegateView = tv.delegate as? NSView {
            return delegateView === host || delegateView.isDescendant(of: host)
        }
        if let view = responder as? NSView {
            return view === host || view.isDescendant(of: host)
        }
        return false
    }

    // Sheets & Popovers
    @Published public var isTemplateGalleryPresented: Bool = false
    @Published public var isNotePickerPresented: Bool = false

    public func presentNotePickerForSelectedCell() {
        guard canvasController.isSelectedVertex, let id = canvasController.selectedCellId else { return }
        pendingCellIdForBinding = id
        pendingCellTitleForBinding = canvasController.selectedCellTitle
        isNotePickerPresented = true
    }

    private var resolvedDarkAppearance: Bool {
        if let appState {
            switch appState.settings.appearance {
            case .dark: return true
            case .light: return false
            case .system:
                return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
        }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Jumps from any bound Node Flow shape to its linked Note, flushing unsaved diagram edits non-blockingly
    /// and pushing a `DiagramReturnTarget` onto the app's return navigation stack.
    public func jumpToBoundNoteFromActiveCanvas(
        noteId: UUID,
        diagramId: UUID? = nil,
        cellId: String? = nil,
        shapeLabel: String? = nil
    ) {
        guard let appState, let summary = appState.referenceNoteSummary(for: noteId), !summary.isDeleted else {
            appState?.showToast(
                L10n.t("未找到绑定的笔记", "Bound note not found"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return
        }
        // Flush any unsaved diagram edits safely without blocking navigation
        canvasController.flushSnapshotNow()

        let resolvedDiagramId = diagramId ?? activeDiagram?.id ?? canvasController.activeDiagramId
        let resolvedDiagramTitle: String = {
            if let id = resolvedDiagramId, let diag = diagrams.first(where: { $0.id == id }) {
                return diag.title
            }
            return activeDiagram?.title ?? L10n.t("节点流图", "Node Flow")
        }()
        let resolvedCellId = cellId ?? canvasController.selectedCellId ?? ""
        let trimmedLabel = (shapeLabel ?? canvasController.selectedCellTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let noteTitle = appState.liveNoteTitle(for: noteId) ?? summary.title
        let resolvedShapeLabel = trimmedLabel.isEmpty
            ? (noteTitle.isEmpty ? L10n.t("未命名节点", "Untitled Node") : noteTitle)
            : trimmedLabel

        if let resolvedDiagramId {
            appState.jumpToNoteFromNodeFlow(
                noteId: noteId,
                diagramId: resolvedDiagramId,
                diagramTitle: resolvedDiagramTitle,
                cellId: resolvedCellId,
                shapeLabel: resolvedShapeLabel
            )
        } else {
            appState.navigateToNote(id: noteId)
        }
    }

    /// Smooth return landing from a bound Note back to its originating Node Flow diagram & shape.
    /// Activates the exact diagram if needed, switches to the cell's page, centers & selects the shape,
    /// and flashes a gentle 0.8s highlight halo.
    public func focusAndSelectCell(
        diagramId: UUID,
        cellId: String,
        pageId: String? = nil,
        isDark: Bool? = nil
    ) {
        bootstrapIfNeeded()
        let effectiveDark = isDark ?? resolvedDarkAppearance
        let resolvedPageId = pageId ?? allBindings.first(where: {
            $0.diagramId == diagramId && $0.cellId == cellId
        })?.pageId

        if activeDiagramId != diagramId {
            activeDiagramId = diagramId
        }
        refreshActiveDiagramBindings()

        performAfterNoteOverlaysReady(for: diagramId) { [weak self] in
            guard let self, self.activeDiagramId == diagramId else { return }
            if self.canvasController.isEngineReady && self.canvasController.activeDiagramId == diagramId {
                self.canvasController.focusAndSelectCell(cellId: cellId, pageId: resolvedPageId, haloDurationMs: 820)
            } else if let target = self.diagrams.first(where: { $0.id == diagramId }) {
                let spotlight = resolvedPageId.map {
                    DrawioSpotlightTarget(diagramId: diagramId, pageId: $0, cellId: cellId)
                }
                self.canvasController.loadDiagram(
                    self.diagramForCanvasLoad(target),
                    darkMode: effectiveDark,
                    spotlight: spotlight,
                    autoBindImportedVertices: false,
                    focusCellId: cellId,
                    haloDurationMs: 820
                )
            }
        }
    }

    /// Binds any vertex cell (unbound or replacing an existing binding) to an existing Note and persists immediately.
    public func bindCellToExistingNote(cellId: String?, noteId: UUID) {
        guard let appState, let summary = appState.referenceNoteSummary(for: noteId), !summary.isDeleted else { return }
        let title = appState.liveNoteTitle(for: noteId) ?? summary.title
        let formattedTitle = LaTeXDisplayFormatter.formatForDisplay(title)
        let displayTitle = formattedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("无标题笔记", "Untitled Note")
            : formattedTitle
        pushAllNoteMetadataOverlays()
        canvasController.bindCellToExistingNote(
            cellId: cellId ?? canvasController.selectedCellId,
            noteId: noteId,
            noteTitle: displayTitle
        )
        splitStudioNoteId = noteId
        appState.showToast(
            L10n.t("已绑定笔记「\(displayTitle)」", "Bound to note \"\(displayTitle)\""),
            icon: "link"
        )
    }

    /// Creates a brand-new Note (optionally with a custom title) and binds the target shape to it immediately.
    @discardableResult
    public func createAndBindNewNoteForCell(cellId: String?, customTitle: String? = nil) -> UUID? {
        guard let appState else { return nil }
        let targetCellId = cellId ?? canvasController.selectedCellId
        let trimmedCustom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedShape = canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = !trimmedCustom.isEmpty
            ? trimmedCustom
            : (!trimmedShape.isEmpty ? trimmedShape : L10n.t("新节点笔记", "New Node Note"))

        let folderId = activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
        let newNoteId = UUID()
        guard let savedId = appState.createNoteWithExplicitId(
            id: newNoteId,
            title: title,
            bodyText: "",
            inFolder: folderId
        ) else {
            return nil
        }
        autoSpawnedNoteIds.insert(savedId)
        appState.reloadAll()
        pushAllNoteMetadataOverlays()
        canvasController.bindCellToExistingNote(
            cellId: targetCellId,
            noteId: savedId,
            noteTitle: title
        )
        splitStudioNoteId = savedId
        appState.showToast(
            L10n.t("已新建并绑定笔记「\(title)」", "Created & bound note \"\(title)\""),
            icon: "link.badge.plus"
        )
        return savedId
    }

    /// Unbinds the selected or specific shape from its note without deleting the note itself.
    public func unbindCell(cellId: String? = nil) {
        canvasController.unbindCell(cellId: cellId ?? canvasController.selectedCellId)
        appState?.showToast(
            L10n.t("已解除笔记绑定（原笔记已保留）", "Unbound note (note preserved)"),
            icon: "link.badge.minus"
        )
    }
    @Published public var pendingCellIdForBinding: String? = nil
    @Published public var pendingCellTitleForBinding: String = ""

    @Published public private(set) var hasMountedWorkspace: Bool = false
    public private(set) var isBootstrapped: Bool = false

    private var autoSpawnedNoteIds: Set<UUID> = []
    private var permanentlyDeletedNoteIds: Set<UUID> = []
    private var previousDirectedEdgesByDiagram: [UUID: Set<DrawioNotePair>] = [:]
    private var failedDiagramSnapshots: [UUID: DrawioSnapshotEvent] = [:]
    private var confirmedDeletedDiagramIds: Set<UUID> = []
    private var unconfirmedSnapshotLifetimes: [UUID: UUID] = [:]
    private var isAwaitingCheckedSnapshotFlush = false
    private var snapshotPersistenceEpoch = UUID()
    private let noteOverlayProjection = DrawioNoteOverlayProjection()
    private var isCanvasFeatureActive = false
    private var noteOverlayPreparationTask: Task<Void, Never>?
    private var noteOverlayPreparationToken = UUID()
    private var noteOverlayRefreshRequested = false
    private var pendingCanvasLoad: PendingCanvasLoad?
    private var cancellables: Set<AnyCancellable> = []

    private struct PendingCanvasLoad {
        let diagramID: UUID
        let action: @MainActor () -> Void
    }

    private static func notePairs(from edges: [DrawioDirectedNoteEdge]) -> Set<DrawioNotePair> {
        Set(edges.map(DrawioNotePair.init))
    }

    public func markWorkspaceMounted() {
        if !hasMountedWorkspace {
            hasMountedWorkspace = true
        }
    }

    public init(database: DatabaseManager?) {
        if let database {
            self.repository = DrawioRepository(database: database)
        } else {
            self.repository = nil
        }
        wireCanvasControllerCallbacks()
    }

    public var activeDiagram: DrawioDiagram? {
        guard let activeDiagramId else { return diagrams.first }
        return diagrams.first(where: { $0.id == activeDiagramId }) ?? diagrams.first
    }

    /// Confirms the current canvas snapshot is durable before graceful termination.
    /// The caller must drain native note writes again after success because edge synchronization can edit notes.
    public func flushSnapshotForTermination(completion: @escaping (Result<Void, Error>) -> Void) {
        guard !isAwaitingCheckedSnapshotFlush else {
            completion(.failure(DrawioSnapshotFlushError.flushAlreadyInProgress))
            return
        }
        isAwaitingCheckedSnapshotFlush = true
        let requestedDiagramId = canvasController.activeDiagramId
        let persistenceEpoch = snapshotPersistenceEpoch
        let canvasLifetime = canvasController.snapshotLifecycleIdentifier
        var receivedSnapshot = false
        canvasController.flushSnapshotChecked(
            consumeSnapshot: { [weak self] snapshot in
                guard let self else { throw DrawioSnapshotFlushError.persistenceUnavailable }
                guard self.snapshotPersistenceEpoch == persistenceEpoch else {
                    throw DrawioSnapshotFlushError.canvasChanged
                }
                receivedSnapshot = true
                try self.persistCanvasSnapshot(snapshot)
                // This validated current-canvas capture supersedes prior failed captures of that diagram.
                self.failedDiagramSnapshots.removeValue(forKey: snapshot.diagramId)
                if self.unconfirmedSnapshotLifetimes[snapshot.diagramId] == canvasLifetime {
                    self.unconfirmedSnapshotLifetimes.removeValue(forKey: snapshot.diagramId)
                }
            },
            completion: { [weak self] result in
                guard let self else {
                    completion(.failure(DrawioSnapshotFlushError.persistenceUnavailable))
                    return
                }
                self.isAwaitingCheckedSnapshotFlush = false
                guard self.snapshotPersistenceEpoch == persistenceEpoch else {
                    completion(.failure(DrawioSnapshotFlushError.canvasChanged))
                    return
                }
                switch result {
                case .failure(let error):
                    if !receivedSnapshot, Self.captureMayBeUnconfirmed(error),
                       let requestedDiagramId,
                       self.unconfirmedSnapshotLifetimes[requestedDiagramId] == nil {
                        self.unconfirmedSnapshotLifetimes[requestedDiagramId] = canvasLifetime
                    }
                    completion(.failure(error))
                case .success:
                    let unresolved = Set(self.failedDiagramSnapshots.keys)
                        .union(self.unconfirmedSnapshotLifetimes.keys)
                    if unresolved.isEmpty {
                        completion(.success(()))
                    } else {
                        completion(.failure(DrawioSnapshotFlushError.unresolvedSnapshots(unresolved.count)))
                    }
                }
            }
        )
    }

    private func persistCanvasSnapshot(_ snapshot: DrawioSnapshotEvent) throws {
        guard !confirmedDeletedDiagramIds.contains(snapshot.diagramId) else {
            throw DrawioSnapshotFlushError.canvasChanged
        }
        guard let repository else {
            failedDiagramSnapshots[snapshot.diagramId] = snapshot
            canvasController.restoreSnapshotDirty(diagramId: snapshot.diagramId)
            throw DrawioSnapshotFlushError.persistenceUnavailable
        }
        do {
            try repository.saveDiagramSnapshotAndBindingsChecked(
                diagramId: snapshot.diagramId,
                xmlContent: snapshot.xmlContent,
                svgPreview: snapshot.svgPreview,
                nodeCount: snapshot.nodeCount,
                edgeCount: snapshot.edgeCount,
                pageCount: snapshot.pageCount,
                bindings: snapshot.bindings
            )
        } catch {
            failedDiagramSnapshots[snapshot.diagramId] = snapshot
            self.canvasController.restoreSnapshotDirty(diagramId: snapshot.diagramId)
            throw error
        }

        canvasController.acknowledgeSnapshotPersistence(diagramId: snapshot.diagramId)

        // Sync newly added/removed directed edges on Draw.io -> NoteLink WikiLinks if enabled
        if let diag = self.diagrams.first(where: { $0.id == snapshot.diagramId }),
           diag.syncEdgesToNoteLinks,
           let appState = self.appState {
            let nextSet = Self.notePairs(from: snapshot.directedEdges)
            let prevSet = self.previousDirectedEdgesByDiagram[snapshot.diagramId]
                ?? Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: diag.xmlContent))
            self.previousDirectedEdgesByDiagram[snapshot.diagramId] = nextSet

            let added = nextSet.subtracting(prevSet)
            for pair in added {
                appState.connectNotesSilently(sourceId: pair.sourceNoteId, targetId: pair.targetNoteId)
            }

            let removed = prevSet.subtracting(nextSet)
            for pair in removed {
                let stillPresentElsewhere = self.diagrams.contains { other in
                    guard other.id != snapshot.diagramId && other.syncEdgesToNoteLinks else { return false }
                    let otherPairs = self.previousDirectedEdgesByDiagram[other.id]
                        ?? Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: other.xmlContent))
                    return otherPairs.contains(pair)
                }
                if !stillPresentElsewhere {
                    appState.disconnectNotesSilently(sourceId: pair.sourceNoteId, targetId: pair.targetNoteId)
                }
            }
        }

        self.reloadDiagramsAndBindings()
        self.appState?.refreshActiveNoteContext()
        // The synchronous Store delivery has committed this diagram's next accepted state.
        // Do not replay an earlier failed delivery over this successfully persisted snapshot.
        failedDiagramSnapshots.removeValue(forKey: snapshot.diagramId)
    }

    private static func captureMayBeUnconfirmed(_ error: Error) -> Bool {
        guard let failure = error as? DrawioSnapshotFlushError else { return true }
        switch failure {
        case .timedOut, .malformedSnapshot, .captureUnconfirmed:
            return true
        default:
            return false
        }
    }

    private func diagramForCanvasLoad(_ stored: DrawioDiagram) -> DrawioDiagram {
        guard let failed = failedDiagramSnapshots[stored.id] else { return stored }
        var recovered = stored
        recovered.xmlContent = failed.xmlContent
        if let preview = failed.svgPreview { recovered.svgPreview = preview }
        recovered.nodeCount = failed.nodeCount
        recovered.edgeCount = failed.edgeCount
        recovered.pageCount = failed.pageCount
        return recovered
    }

    /// Call immediately after the backing store has been successfully replaced.
    public func invalidateSnapshotsAfterStoreReplacement() {
        snapshotPersistenceEpoch = UUID()
        canvasController.invalidateSnapshotCapturesAfterStoreReplacement()
        failedDiagramSnapshots.removeAll()
        unconfirmedSnapshotLifetimes.removeAll()
        confirmedDeletedDiagramIds.removeAll()
        releaseNoteOverlayProjection()
        pendingCanvasLoad = nil
    }

    /// An explicit successful replacement supersedes the prior canvas intent for this diagram.
    func acknowledgeDiagramReplacement(id: UUID) {
        snapshotPersistenceEpoch = UUID()
        confirmedDeletedDiagramIds.remove(id)
        failedDiagramSnapshots.removeValue(forKey: id)
        unconfirmedSnapshotLifetimes.removeValue(forKey: id)
    }

    // MARK: - Bootstrap & Reload

    public func bootstrapIfNeeded() {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        if let appState {
            let lockedIds = (appState.activeNoteSummaries + appState.recentlyDeletedNoteSummaries)
                .filter { $0.isLocked && !appState.isNoteUnlocked($0.id) }
                .map(\.id)
            if !lockedIds.isEmpty {
                try? repository?.redactLockedNotesInAllDiagrams(noteIds: lockedIds)
            }
        }
        reloadDiagramsAndBindings()

        if diagrams.isEmpty, let repository {
            if let seeded = try? repository.createDiagram(
                title: L10n.t("节点流图画布", "Node Flow Blueprint"),
                icon: "flowchart",
                accentHex: "#F08705",
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: false
            ) {
                diagrams = [seeded]
                activeDiagramId = seeded.id
            }
        } else if activeDiagramId == nil {
            activeDiagramId = diagrams.first?.id
        }
        refreshActiveDiagramBindings()
    }

    public func resetAfterBackupRestore(isDark: Bool) {
        invalidateSnapshotsAfterStoreReplacement()
        autoSpawnedNoteIds.removeAll()
        permanentlyDeletedNoteIds.removeAll()
        previousDirectedEdgesByDiagram.removeAll()
        if let appState {
            let lockedIds = (appState.activeNoteSummaries + appState.recentlyDeletedNoteSummaries)
                .filter { $0.isLocked && !appState.isNoteUnlocked($0.id) }
                .map(\.id)
            if !lockedIds.isEmpty {
                try? repository?.redactLockedNotesInAllDiagrams(noteIds: lockedIds)
            }
        }
        reloadDiagramsAndBindings()
        if let restored = activeDiagram {
            selectDiagram(id: restored.id, isDark: isDark, forceReload: true, skipPreFlush: true)
        }
    }

    public func reloadDiagramsAndBindings() {
        guard let repository else { return }
        reloadPadFolders()
        if var fetchedDiagrams = try? repository.fetchAllDiagrams() {
            for idx in fetchedDiagrams.indices {
                if let counts = DrawioRepository.countXMLVerticesAndEdges(in: fetchedDiagrams[idx].xmlContent),
                   (counts.nodes > 0 || counts.edges > 0),
                   (counts.nodes != fetchedDiagrams[idx].nodeCount || counts.edges != fetchedDiagrams[idx].edgeCount) {
                    fetchedDiagrams[idx].nodeCount = counts.nodes
                    fetchedDiagrams[idx].edgeCount = counts.edges
                    try? repository.updateCachedMetrics(
                        diagramId: fetchedDiagrams[idx].id,
                        nodeCount: counts.nodes,
                        edgeCount: counts.edges
                    )
                }
            }
            if diagrams != fetchedDiagrams {
                diagrams = fetchedDiagrams
            }
            for d in fetchedDiagrams where previousDirectedEdgesByDiagram[d.id] == nil {
                previousDirectedEdgesByDiagram[d.id] = Self.notePairs(
                    from: DrawioCompilerEngine.extractDirectedEdges(fromXML: d.xmlContent)
                )
            }
        }
        if let fetchedBindings = try? repository.fetchAllBindings() {
            if allBindings != fetchedBindings {
                allBindings = fetchedBindings
            }
        }
        if let activeId = activeDiagramId, !diagrams.contains(where: { $0.id == activeId }) {
            activeDiagramId = diagrams.first?.id
        } else if activeDiagramId == nil {
            activeDiagramId = diagrams.first?.id
        }
        refreshActiveDiagramBindings()
    }

    private func refreshActiveDiagramBindings() {
        guard let activeId = activeDiagram?.id else {
            if !activeDiagramBindings.isEmpty { activeDiagramBindings = [] }
            return
        }
        let filtered = allBindings.filter { $0.diagramId == activeId }
        if activeDiagramBindings != filtered {
            activeDiagramBindings = filtered
        }
    }

    public func backlinks(forNote noteId: UUID) -> [DrawioNoteBacklink] {
        guard let repository else { return [] }
        return (try? repository.fetchDiagramBacklinks(forNote: noteId)) ?? []
    }

    // MARK: - Diagram Selection & CRUD

    public func selectDiagram(
        id: UUID,
        isDark: Bool,
        spotlight: DrawioSpotlightTarget? = nil,
        autoBindImportedVertices: Bool = false,
        forceReload: Bool = false,
        skipPreFlush: Bool = false
    ) {
        if !skipPreFlush,
           let currentLoadedId = canvasController.activeDiagramId,
           currentLoadedId != id {
            canvasController.flushSnapshotNow()
        }
        if activeDiagramId != id {
            activeDiagramId = id
        }
        refreshActiveDiagramBindings()
        if let target = diagrams.first(where: { $0.id == id }) {
            if previousDirectedEdgesByDiagram[target.id] == nil {
                previousDirectedEdgesByDiagram[target.id] = Self.notePairs(
                    from: DrawioCompilerEngine.extractDirectedEdges(fromXML: target.xmlContent)
                )
            }
            // Complete metadata overlays before loading so the first canvas render has genuine note metrics.
            performAfterNoteOverlaysReady(for: id) { [weak self] in
                guard let self, self.activeDiagramId == id,
                      let currentTarget = self.diagrams.first(where: { $0.id == id }) else { return }
                if !forceReload
                    && !autoBindImportedVertices
                    && self.canvasController.isEngineReady
                    && self.canvasController.activeDiagramId == id {
                    self.canvasController.pushPreferences(autoBindNewNodes: currentTarget.autoBindNewNodes, darkMode: isDark)
                    if let spotlight, spotlight.diagramId == id {
                        self.canvasController.spotlight(
                            pageId: spotlight.pageId,
                            cellId: spotlight.cellId,
                            noteId: spotlight.noteId,
                            preferReadableZoom: spotlight.pageId != nil && spotlight.cellId != nil
                        )
                    }
                } else {
                    self.canvasController.loadDiagram(
                        self.diagramForCanvasLoad(currentTarget),
                        darkMode: isDark,
                        spotlight: spotlight,
                        autoBindImportedVertices: autoBindImportedVertices
                    )
                }
            }

            if let spotlightNoteId = spotlight?.noteId, containsActiveNote(id: spotlightNoteId) {
                splitStudioNoteId = spotlightNoteId
                isSplitStudioVisible = true
            } else if isSplitStudioVisible, followCanvasSelection,
                      let spotlight, spotlight.diagramId == id,
                      let pageId = spotlight.pageId, let cellId = spotlight.cellId,
                      !activeDiagramBindings.contains(where: { binding in
                          binding.pageId == pageId && binding.cellId == cellId && containsActiveNote(id: binding.noteId)
                      }) {
                isSplitStudioVisible = false
            } else if splitStudioNoteId.map({ !containsActiveNote(id: $0) }) ?? true {
                let fallbackSelected = appState?.selectedNoteId.flatMap { containsActiveNote(id: $0) ? $0 : nil }
                splitStudioNoteId = liveActiveDiagramBindings.first?.noteId ?? fallbackSelected
            }
        }
    }

    @discardableResult
    public func createBlankDiagram(
        title: String = "",
        folderId: UUID? = nil,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository else { return nil }
        canvasController.flushSnapshotNow()
        let effectiveTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("新建节点流图", "New Node Flow")
            : title
        do {
            let created = try repository.createDiagram(
                title: effectiveTitle,
                folderId: folderId,
                icon: "square.on.circle",
                accentHex: "#F08705",
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: false
            )
            reloadDiagramsAndBindings()
            selectDiagram(id: created.id, isDark: isDark)
            appState?.showToast(
                L10n.t("已创建节点流图「\(created.title)」", "Created Node Flow \"\(created.title)\""),
                icon: "square.on.circle"
            )
            return created
        } catch {
            appState?.showToast(
                L10n.t("创建节点流图失败：\(error.localizedDescription)", "Could not create Node Flow: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    @discardableResult
    public func createDiagramFromTemplate(
        _ template: DrawioBuiltInTemplate,
        createLinkedNotes: Bool = true,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        if template == .blankCanvas {
            return createBlankDiagram(title: L10n.t("未命名节点流图", "Untitled Node Flow"), isDark: isDark)
        }
        canvasController.flushSnapshotNow()
        let folderId = appState.resolvedCreationFolderId()
        var createdNoteIds: [UUID] = []

        let compiled = DrawioCompilerEngine.buildTemplateXML(template: template) { moduleTitle, defaultBody in
            guard createLinkedNotes else { return nil }
            let noteId = appState.createNoteWithExplicitId(
                id: UUID(),
                title: moduleTitle,
                bodyText: defaultBody,
                inFolder: folderId
            )
            if let noteId {
                createdNoteIds.append(noteId)
            }
            return noteId
        }

        do {
            let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: compiled.xml)
            var created = try repository.createDiagram(
                title: template.title,
                folderId: folderId,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                icon: template.icon,
                accentHex: template.accentHex,
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: false
            )
            let bindings = compiled.bindings.map {
                DrawioNodeBinding(
                    diagramId: created.id,
                    pageId: "page-1",
                    pageName: template.title,
                    cellId: $0.cellId,
                    cellLabel: $0.label,
                    noteId: $0.noteId
                )
            }
            let effectiveNodeCount = max(created.nodeCount, bindings.count)
            created.nodeCount = effectiveNodeCount
            created.edgeCount = compiled.edgeCount
            try repository.saveDiagramSnapshotAndBindings(
                diagramId: created.id,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                nodeCount: effectiveNodeCount,
                edgeCount: compiled.edgeCount,
                pageCount: 1,
                bindings: bindings
            )
            let templateEdges = DrawioCompilerEngine.extractDirectedEdges(fromXML: compiled.xml)
            previousDirectedEdgesByDiagram[created.id] = Self.notePairs(from: templateEdges)
            appState.reloadAll()
            if createLinkedNotes {
                for edge in templateEdges {
                    appState.connectNotesSilently(sourceId: edge.sourceNoteId, targetId: edge.targetNoteId)
                }
            }
            reloadDiagramsAndBindings()
            selectDiagram(id: created.id, isDark: isDark)
            if let firstNote = createdNoteIds.first {
                splitStudioNoteId = firstNote
            }
            appState.showToast(
                L10n.t("已创建「\(template.title)」并关联 \(createdNoteIds.count) 篇笔记", "Created \"\(template.title)\" with \(createdNoteIds.count) linked notes"),
                icon: "sparkles"
            )
            return created
        } catch {
            appState.showToast(
                L10n.t("模板创建失败：\(error.localizedDescription)", "Template creation failed: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    public func renameDiagram(id: UUID, newTitle: String) {
        guard let repository, var target = diagrams.first(where: { $0.id == id }) else { return }
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != target.title else { return }
        target.title = trimmed
        if (try? repository.saveDiagram(target)) != nil {
            reloadDiagramsAndBindings()
        }
    }

    public func togglePinDiagram(id: UUID) {
        guard let repository, var target = diagrams.first(where: { $0.id == id }) else { return }
        target.isPinned.toggle()
        if (try? repository.saveDiagram(target)) != nil {
            reloadDiagramsAndBindings()
            appState?.showToast(
                target.isPinned ? L10n.t("已置顶节点流图", "Pinned Node Flow") : L10n.t("已取消置顶", "Unpinned Node Flow"),
                icon: target.isPinned ? "pin.fill" : "pin.slash"
            )
        }
    }

    public func toggleAutoBindNewNodes(id: UUID) {
        guard let repository, var target = diagrams.first(where: { $0.id == id }) else { return }
        target.autoBindNewNodes.toggle()
        if (try? repository.saveDiagram(target)) != nil {
            reloadDiagramsAndBindings()
            if activeDiagram?.id == id {
                canvasController.pushPreferences(autoBindNewNodes: target.autoBindNewNodes)
            }
            appState?.showToast(
                target.autoBindNewNodes
                    ? L10n.t("新建形状自动绑定笔记：开启", "Auto-Bind Note on New Shapes: ON")
                    : L10n.t("新建形状自动绑定笔记：关闭", "Auto-Bind Note on New Shapes: OFF"),
                icon: target.autoBindNewNodes ? "link.badge.plus" : "link"
            )
        }
    }

    public func toggleSyncEdgesToNoteLinks(id: UUID) {
        guard let repository, var target = diagrams.first(where: { $0.id == id }) else { return }
        target.syncEdgesToNoteLinks.toggle()
        if (try? repository.saveDiagram(target)) != nil {
            reloadDiagramsAndBindings()
            appState?.showToast(
                target.syncEdgesToNoteLinks
                    ? L10n.t("连线自动同步双链：开启", "Edge → Note WikiLink Sync: ON")
                    : L10n.t("连线自动同步双链：关闭", "Edge → Note WikiLink Sync: OFF"),
                icon: "arrow.triangle.branch"
            )
        }
    }

    public func updateDiagramAppearance(id: UUID, icon: String? = nil, accentHex: String? = nil) {
        guard let repository, var target = diagrams.first(where: { $0.id == id }) else { return }
        if let icon { target.icon = icon }
        if let accentHex { target.accentHex = accentHex }
        if (try? repository.saveDiagram(target)) != nil {
            reloadDiagramsAndBindings()
        }
    }

    public func duplicateDiagram(id: UUID, isDark: Bool) {
        guard repository != nil else { return }
        if canvasController.isEngineReady && canvasController.activeDiagramId == id {
            canvasController.flushSnapshotNow { [weak self] in
                self?.performDuplicateDiagram(id: id, isDark: isDark)
            }
        } else {
            performDuplicateDiagram(id: id, isDark: isDark)
        }
    }

    private func performDuplicateDiagram(id: UUID, isDark: Bool) {
        guard let repository else { return }
        if let copy = try? repository.duplicateDiagram(id: id) {
            previousDirectedEdgesByDiagram[copy.id] = []
            reloadDiagramsAndBindings()
            selectDiagram(id: copy.id, isDark: isDark)
            appState?.showToast(L10n.t("已复制节点流图", "Duplicated Node Flow"), icon: "doc.on.doc")
        }
    }

    public func deleteDiagram(id: UUID, isDark: Bool) {
        guard let repository else { return }
        do {
            try repository.deleteDiagram(id: id)
            acknowledgeDiagramReplacement(id: id)
            confirmedDeletedDiagramIds.insert(id)
            previousDirectedEdgesByDiagram.removeValue(forKey: id)
            reloadDiagramsAndBindings()
            if diagrams.isEmpty {
                _ = createBlankDiagram(title: L10n.t("未命名节点流图", "Untitled Node Flow"), isDark: isDark)
            } else if let nextId = activeDiagram?.id {
                selectDiagram(id: nextId, isDark: isDark)
            }
            appState?.refreshActiveNoteContext()
            appState?.showToast(L10n.t("已删除节点流图（关联笔记已保留）", "Deleted Node Flow (linked notes preserved)"), icon: "trash")
        } catch {
            appState?.showToast(
                L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
        }
    }

    // MARK: - Bi-Directional Compilers & Local .drawio File Import / Export

    /// Compiles a single Note's hierarchy (Title, Headings, Subheadings, Checklists, LaTeX) into a new Draw.io diagram.
    @discardableResult
    public func compileNoteToDiagram(
        note: Note,
        direction: DrawioFlowDirection = .leftToRight,
        splitHeadingsIntoSubNotes: Bool = false,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        guard !note.isDeleted else {
            appState.showToast(L10n.t("无法编译已删除的笔记", "Cannot compile a deleted note in Recently Deleted"), icon: "trash", isError: true)
            return nil
        }
        guard !note.isLocked || appState.isNoteUnlocked(note.id) else {
            appState.showToast(L10n.t("请先解锁笔记再生成节点流图", "Unlock note before compiling to Node Flow"), icon: "lock.fill", isError: true)
            return nil
        }
        canvasController.flushSnapshotNow()

        var childNoteIdsByParagraphId: [UUID: UUID] = [:]
        if splitHeadingsIntoSubNotes {
            for seg in note.document.segments {
                if case .richText(_, let paragraphs) = seg {
                    var skippedFirstTitle = false
                    for p in paragraphs {
                        let txt = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !txt.isEmpty else { continue }
                        if !skippedFirstTitle && (p.style == .title || txt.caseInsensitiveCompare(note.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame) {
                            skippedFirstTitle = true
                            continue
                        }
                        if p.style == .heading || p.style == .subheading {
                            if let subId = appState.createNoteWithExplicitId(
                                id: UUID(),
                                title: txt,
                                bodyText: "Sub-module spawned from \"\(note.title.isEmpty ? "Note" : note.title)\".",
                                inFolder: note.folderId
                            ) {
                                childNoteIdsByParagraphId[p.id] = subId
                            }
                        }
                    }
                }
            }
            if !childNoteIdsByParagraphId.isEmpty {
                appState.reloadAll()
                for subId in childNoteIdsByParagraphId.values {
                    appState.connectNotesSilently(sourceId: note.id, targetId: subId)
                }
            }
        }

        let compiled = DrawioCompilerEngine.compileSingleNoteStructureToXML(
            note: note,
            direction: direction,
            childNoteIdsByParagraphId: childNoteIdsByParagraphId
        )
        let baseTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("笔记节点流图", "Note Flow") : note.title
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: compiled.xml)
        do {
            let created = try repository.createDiagram(
                title: "\(baseTitle) — \(L10n.t("节点流图", "Node Flow"))",
                folderId: note.folderId,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                icon: "flowchart",
                accentHex: "#2563EB"
            )
            let bindings = compiled.bindings.map {
                DrawioNodeBinding(
                    diagramId: created.id,
                    pageId: "page-1",
                    pageName: baseTitle,
                    cellId: $0.cellId,
                    cellLabel: $0.label,
                    noteId: $0.noteId
                )
            }
            try repository.saveDiagramSnapshotAndBindings(
                diagramId: created.id,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                nodeCount: max(1, max(created.nodeCount, bindings.count)),
                edgeCount: compiled.edgeCount,
                pageCount: 1,
                bindings: bindings
            )
            previousDirectedEdgesByDiagram[created.id] = Self.notePairs(
                from: DrawioCompilerEngine.extractDirectedEdges(fromXML: compiled.xml)
            )
            reloadDiagramsAndBindings()
            appState.openDrawioStudio(diagramId: created.id, spotlightNoteId: note.id)
            appState.showToast(L10n.t("已将笔记结构生成节点流图", "Compiled note structure into Node Flow"), icon: "wand.and.stars")
            return created
        } catch {
            appState.showToast(L10n.t("生成失败：\(error.localizedDescription)", "Compile failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    /// Compiles all readable active notes inside `folderId` (or all readable notes when `nil`) + their `NoteLink`s into a Node Flow diagram.
    @discardableResult
    public func compileFolderSubgraphToDiagram(
        folderId: UUID?,
        direction: DrawioFlowDirection = .leftToRight,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        canvasController.flushSnapshotNow()

        let resolvedFolder = folderId.flatMap { appState.foldersById[$0] }
        guard let candidateNotes = try? readableNotesForCanvasAction(folderId: resolvedFolder?.id) else { return nil }
        let diagTitle: String
        if let folder = resolvedFolder {
            diagTitle = "\(folder.name) — \(L10n.t("节点流图", "Node Flow"))"
        } else {
            diagTitle = L10n.t("知识库节点流图", "Workspace Node Flow")
        }

        guard !candidateNotes.isEmpty else {
            appState.showToast(L10n.t("没有可编译的未锁定笔记", "No unlocked notes found to compile"), icon: "exclamationmark.circle", isError: true)
            return nil
        }

        let compiled = DrawioCompilerEngine.compileNotesSubgraphToXML(
            notes: candidateNotes,
            links: appState.allLinks,
            diagramTitle: diagTitle,
            direction: direction
        )
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: compiled.xml)

        do {
            let created = try repository.createDiagram(
                title: diagTitle,
                folderId: folderId,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                icon: "point.3.connected.trianglepath.dotted",
                accentHex: "#7C3AED"
            )
            let bindings = compiled.bindings.map {
                DrawioNodeBinding(
                    diagramId: created.id,
                    pageId: "page-1",
                    pageName: diagTitle,
                    cellId: $0.cellId,
                    cellLabel: $0.label,
                    noteId: $0.noteId
                )
            }
            try repository.saveDiagramSnapshotAndBindings(
                diagramId: created.id,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                nodeCount: max(created.nodeCount, bindings.count),
                edgeCount: compiled.edgeCount,
                pageCount: 1,
                bindings: bindings
            )
            previousDirectedEdgesByDiagram[created.id] = Self.notePairs(
                from: DrawioCompilerEngine.extractDirectedEdges(fromXML: compiled.xml)
            )
            reloadDiagramsAndBindings()
            appState.openDrawioStudio(diagramId: created.id)
            appState.showToast(
                L10n.t("已将 \(bindings.count) 篇笔记生成节点流图", "Compiled \(bindings.count) notes into Node Flow"),
                icon: "sparkles"
            )
            return created
        } catch {
            appState.showToast(
                L10n.t("子图生成失败：\(error.localizedDescription)", "Subgraph compile failed: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    /// Flushes any active canvas edit/snapshot asynchronously when WebKit is live, then synthesizes the target diagram into a Note.
    public func requestSynthesizeDiagramToNote(id: UUID? = nil) {
        appState?.flushPendingSaves(flushDrawioCanvas: false)
        let targetId = id ?? activeDiagram?.id
        if canvasController.isEngineReady && (targetId == nil || targetId == canvasController.activeDiagramId) {
            canvasController.flushSnapshotNow { [weak self] in
                _ = self?.synthesizeDiagramToNote(id: targetId)
            }
        } else {
            _ = synthesizeDiagramToNote(id: targetId)
        }
    }

    /// Reverse-compiles the active (or specified) Draw.io diagram in topological flow order into a comprehensive Synthesis Note.
    @discardableResult
    public func synthesizeActiveDiagramToNote() -> Note? {
        synthesizeDiagramToNote(id: nil)
    }

    @discardableResult
    public func synthesizeDiagramToNote(id: UUID? = nil) -> Note? {
        guard let appState else { return nil }
        appState.flushPendingSaves(flushDrawioCanvas: false)
        let resolvedDiagram: DrawioDiagram?
        if let id {
            resolvedDiagram = diagrams.first(where: { $0.id == id }) ?? (try? repository?.fetchDiagram(id: id))
        } else {
            resolvedDiagram = activeDiagram
        }
        guard let diagram = resolvedDiagram else { return nil }

        let bindings = allBindings.filter { $0.diagramId == diagram.id }
        let edges = DrawioCompilerEngine.extractDirectedEdges(fromXML: diagram.xmlContent)
        let unlockedIds = Set(appState.readableActiveNoteMetadata.map(\.id))
        let requiredNoteIds = bindings.map(\.noteId)
            + edges.flatMap { [$0.sourceNoteId, $0.targetNoteId] }
        guard let notesById = try? existingNotesForCanvasEvents(ids: requiredNoteIds) else { return nil }
        let doc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(
            diagram: diagram,
            bindings: bindings,
            directedEdges: edges,
            notesById: notesById,
            unlockedNoteIds: unlockedIds
        )

        let targetFolder = diagram.folderId ?? appState.resolvedCreationFolderId()
        guard let createdNote = appState.createSynthesisNote(document: doc, inFolder: targetFolder) else {
            return nil
        }
        splitStudioNoteId = createdNote.id
        isSplitStudioVisible = true
        appState.showToast(L10n.t("已从节点流图汇总生成笔记", "Synthesized specification note from Node Flow"), icon: "doc.richtext")
        return createdNote
    }

    /// Imports one or more local `.drawio` / `.xml` files from disk into Aexus Notes Node Flow,
    /// with an interactive option to auto-bind all imported primary vertices 1:1 to real Notes!
    public func importDrawioFilesFromDisk(autoCreateNotesForImportedVertices: Bool = false, isDark: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = L10n.t("导入节点流图 (.drawio / .xml)", "Import Node Flow (.drawio / .xml)")
        panel.prompt = L10n.t("导入", "Import")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var allowed: [UTType] = [.xml, .plainText]
        if let drawioUT = UTType(filenameExtension: "drawio") {
            allowed.insert(drawioUT, at: 0)
        }
        panel.allowedContentTypes = allowed

        let autoBindCheckbox = NSButton(
            checkboxWithTitle: L10n.t("自动为导入图形中的核心节点创建并绑定独立笔记 (1:1 融合)", "Auto-create & bind 1:1 notes for imported shapes"),
            target: nil,
            action: nil
        )
        autoBindCheckbox.state = autoCreateNotesForImportedVertices ? .on : .off
        autoBindCheckbox.frame = NSRect(x: 0, y: 0, width: 380, height: 26)
        panel.accessoryView = autoBindCheckbox
        panel.isAccessoryViewDisclosed = true

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let shouldAutoBind = (autoBindCheckbox.state == .on)
        var lastCreated: DrawioDiagram?
        for url in panel.urls {
            if let imported = importDrawioFile(at: url, autoBindVertices: shouldAutoBind, isDark: isDark, selectImmediately: false) {
                lastCreated = imported
            }
        }
        if let lastCreated {
            reloadDiagramsAndBindings()
            selectDiagram(id: lastCreated.id, isDark: isDark, autoBindImportedVertices: shouldAutoBind)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.canvasController.flushSnapshotNow()
            }
            appState?.showToast(
                L10n.t("已导入「\(lastCreated.title)」", "Imported \"\(lastCreated.title)\""),
                icon: "square.and.arrow.down"
            )
        }
    }

    @discardableResult
    public func importDrawioFile(
        at url: URL,
        autoBindVertices: Bool = false,
        isDark: Bool = false,
        selectImmediately: Bool = true
    ) -> DrawioDiagram? {
        bootstrapIfNeeded()
        guard let repository,
              let rawXML = try? String(contentsOf: url, encoding: .utf8),
              !rawXML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: rawXML, isDark: isDark)
        let created: DrawioDiagram
        do {
            created = try repository.createDiagram(
                title: baseName.isEmpty ? L10n.t("导入的节点流图", "Imported Node Flow") : baseName,
                folderId: appState?.resolvedCreationFolderId(),
                xmlContent: rawXML,
                svgPreview: previewSVG,
                icon: "square.and.arrow.down",
                accentHex: "#F08705",
                autoBindNewNodes: autoBindVertices,
                syncEdgesToNoteLinks: true,
                indexBindings: true
            )
        } catch {
            appState?.showToast(
                L10n.t("无法导入节点流图：\(error.localizedDescription)", "Could not import Node Flow: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle",
                isError: true
            )
            return nil
        }
        previousDirectedEdgesByDiagram[created.id] = Self.notePairs(
            from: DrawioCompilerEngine.extractDirectedEdges(fromXML: rawXML)
        )
        if selectImmediately {
            reloadDiagramsAndBindings()
            selectDiagram(id: created.id, isDark: isDark, autoBindImportedVertices: autoBindVertices)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.canvasController.flushSnapshotNow()
            }
            appState?.showToast(
                L10n.t("已导入「\(created.title)」", "Imported \"\(created.title)\""),
                icon: "square.and.arrow.down"
            )
        }
        return created
    }

    public func batchBindUnboundNodesOnActiveCanvas() {
        canvasController.autoBindAllUnboundVertices()
        appState?.showToast(L10n.t("已为未绑定形状创建并关联笔记", "Bound unbound shapes to notes"), icon: "link.badge.plus")
    }

    /// Scrubs projected spec/LaTeX labels and refreshes `svg_preview` across ALL SQLite diagrams AND the live WebKit canvas,
    /// even when `DrawioStudioStore` has not yet been bootstrapped in the current session.
    public func redactLockedNotesEverywhere(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        try? repository?.redactLockedNotesInAllDiagrams(noteIds: noteIds)
        canvasController.redactLockedNotesAcrossAllPages(noteIds)
        if isBootstrapped {
            reloadDiagramsAndBindings()
            pushAllNoteMetadataOverlays()
        }
    }

    public func handleNotesPermanentlyDeleted(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        for nid in noteIds {
            permanentlyDeletedNoteIds.insert(nid)
            autoSpawnedNoteIds.remove(nid)
            if splitStudioNoteId == nid {
                splitStudioNoteId = nil
            }
        }
        try? repository?.stripDeletedNotesFromAllDiagrams(noteIds: noteIds)
        canvasController.unbindNotesFromAllPages(noteIds)
        if isBootstrapped {
            reloadDiagramsAndBindings()
            pushAllNoteMetadataOverlays()
        }
    }

    // MARK: - Canvas Insert, Drag-Drop, Spec Projection & Outline Expansion

    public func insertNoteOntoActiveCanvas(noteId: UUID, dropPoint: CGPoint? = nil) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted else { return }
        let isUnlocked = !note.isLocked || appState.isNoteUnlocked(note.id)
        let c = isUnlocked ? DrawioCompilerEngine.countChecklist(in: note.document) : (done: 0, total: 0)
        var metaParts: [String] = []
        if !isUnlocked {
            metaParts.append(L10n.t("🔒 已锁定", "🔒 Locked"))
        } else {
            if c.total > 0 { metaParts.append("✓ \(c.done)/\(c.total)") }
            if !note.tags.isEmpty { metaParts.append(note.tags.prefix(2).map { "#\($0)" }.joined(separator: " ")) }
        }
        let payload = DrawioCanvasInsertNotePayload(
            noteId: note.id,
            title: note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title,
            subtitle: metaParts.joined(separator: " · ")
        )
        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: [payload], edges: [], dropPoint: dropPoint)
        splitStudioNoteId = note.id
    }

    public func insertFolderSubgraphOntoActiveCanvas(folderId: UUID, dropPoint: CGPoint? = nil) {
        guard let appState else { return }
        guard let folderNotes = try? readableNotesForCanvasAction(folderId: folderId) else { return }
        guard !folderNotes.isEmpty else {
            appState.showToast(L10n.t("文件夹内没有未锁定的笔记", "Folder has no unlocked notes"), icon: "folder", isError: true)
            return
        }
        let validIds = Set(folderNotes.map(\.id))
        let payloads: [DrawioCanvasInsertNotePayload] = folderNotes.map { n in
            let c = DrawioCompilerEngine.countChecklist(in: n.document)
            let sub = c.total > 0 ? "✓ \(c.done)/\(c.total)" : (n.tags.first.map { "#\($0)" } ?? "")
            return DrawioCanvasInsertNotePayload(
                noteId: n.id,
                title: n.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : n.title,
                subtitle: sub
            )
        }
        let edges: [DrawioDirectedNoteEdge] = appState.allLinks
            .filter { validIds.contains($0.sourceNoteId) && validIds.contains($0.targetNoteId) }
            .map { DrawioDirectedNoteEdge(sourceNoteId: $0.sourceNoteId, targetNoteId: $0.targetNoteId) }

        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: payloads, edges: edges, dropPoint: dropPoint)
        appState.showToast(
            L10n.t("已将文件夹中的 \(payloads.count) 篇笔记插入画布", "Inserted \(payloads.count) notes from folder onto canvas"),
            icon: "folder.badge.plus"
        )
    }

    public func handleCanvasDropToken(_ rawToken: String, at location: CGPoint) -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("aexus-note:") {
            let uuidStr = String(trimmed.dropFirst("aexus-note:".count))
            if let uuid = UUID(uuidString: uuidStr) {
                insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location)
                return true
            }
        } else if trimmed.hasPrefix("note:") {
            let uuidStr = String(trimmed.dropFirst("note:".count))
            if let uuid = UUID(uuidString: uuidStr) {
                insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location)
                return true
            }
        } else if trimmed.hasPrefix("aexus-folder:") {
            let uuidStr = String(trimmed.dropFirst("aexus-folder:".count))
            if let uuid = UUID(uuidString: uuidStr) {
                insertFolderSubgraphOntoActiveCanvas(folderId: uuid, dropPoint: location)
                return true
            }
        } else if trimmed.hasPrefix("folder:") {
            let uuidStr = String(trimmed.dropFirst("folder:".count))
            if let uuid = UUID(uuidString: uuidStr) {
                insertFolderSubgraphOntoActiveCanvas(folderId: uuid, dropPoint: location)
                return true
            }
        } else if let uuid = UUID(uuidString: trimmed), containsActiveNote(id: uuid) {
            insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location)
            return true
        }
        return false
    }

    public func projectNoteSpecToCanvasCell(noteId: UUID, cellId: String? = nil) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else {
            return
        }
        let title = note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title
        var firstLatex: String? = nil
        for seg in note.document.segments {
            if case .latex(_, let expr) = seg, !expr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                firstLatex = expr
                break
            }
            if case .richText(_, let paras) = seg {
                for p in paras {
                    for run in p.runs {
                        if let latex = run.latexExpression, !latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            firstLatex = latex
                            break
                        }
                    }
                    if firstLatex != nil { break }
                }
            }
            if firstLatex != nil { break }
        }

        let c = DrawioCompilerEngine.countChecklist(in: note.document)
        var summaryParts: [String] = []
        if c.total > 0 { summaryParts.append("Tasks \(c.done)/\(c.total)") }
        let snip = note.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !snip.isEmpty { summaryParts.append(String(snip.prefix(64))) }

        canvasController.projectNoteSpecOntoCell(
            cellId: cellId,
            noteId: noteId,
            title: title,
            specSubtitle: summaryParts.joined(separator: " · "),
            latexFormula: firstLatex
        )
        appState.showToast(
            firstLatex != nil
                ? L10n.t("已将笔记标题与 LaTeX 公式投射到形状", "Projected Note title & LaTeX formula onto shape")
                : L10n.t("已将笔记摘要投射到形状", "Projected Note summary onto shape"),
            icon: "sparkles.rectangle.stack"
        )
    }

    public func expandNoteOutlineDownstreamOnCanvas(noteId: UUID, cellId: String) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else {
            return
        }
        var items: [String] = []
        var skippedTitle = false
        for seg in note.document.segments {
            if case .richText(_, let paras) = seg {
                for p in paras {
                    let txt = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !txt.isEmpty else { continue }
                    if !skippedTitle && (p.style == .title || txt.caseInsensitiveCompare(note.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame) {
                        skippedTitle = true
                        continue
                    }
                    if p.style == .heading || p.style == .subheading || p.style == .checklist || p.style == .bulletList || p.style == .numberedList {
                        items.append(String(txt.prefix(54)))
                    }
                }
            }
        }
        guard !items.isEmpty else {
            appState.showToast(
                L10n.t("请先在笔记中添加标题或列表项后再展开子节点", "Add headings or list items in the note first to expand downstream"),
                icon: "list.bullet.indent",
                isError: true
            )
            return
        }

        var childSpecs: [(title: String, noteId: UUID?)] = []
        for title in items.prefix(10) {
            let subId = appState.createNoteWithExplicitId(
                id: UUID(),
                title: title,
                bodyText: "",
                inFolder: note.folderId
            )
            if let subId {
                autoSpawnedNoteIds.insert(subId)
                appState.connectNotesSilently(sourceId: note.id, targetId: subId)
            }
            childSpecs.append((title: title, noteId: subId))
        }
        appState.reloadAll()
        pushAllNoteMetadataOverlays()
        canvasController.expandDownstreamChildren(parentCellId: cellId, children: childSpecs)
        appState.showToast(
            L10n.t("已将 \(childSpecs.count) 个大纲项展开为下游关联节点", "Expanded \(childSpecs.count) outline items as linked downstream nodes"),
            icon: "arrow.triangle.branch"
        )
    }

    // MARK: - Live Overlay Metadata Push & Native -> Canvas Title Sync

    public func pushAllNoteMetadataOverlays() {
        prepareNoteOverlays(allowCancellationRetry: true)
    }

    func hasPendingCanvasLoad(for diagramID: UUID) -> Bool {
        pendingCanvasLoad?.diagramID == diagramID
    }

    private func performAfterNoteOverlaysReady(
        for diagramID: UUID,
        _ action: @escaping @MainActor () -> Void
    ) {
        pendingCanvasLoad = PendingCanvasLoad(diagramID: diagramID, action: action)
        pushAllNoteMetadataOverlays()
    }

    private func releaseNoteOverlayProjection() {
        noteOverlayPreparationToken = UUID()
        noteOverlayPreparationTask?.cancel()
        noteOverlayPreparationTask = nil
        noteOverlayRefreshRequested = false
        noteOverlayProjection.release()
    }

    private func publishNoteOverlays(_ metadata: [DrawioNoteOverlayMetadata]) {
        let combined = metadata + detachedNoteOverlayMetadata()
        canvasController.syncNoteMetadataOverlays(combined)
        let load = pendingCanvasLoad
        pendingCanvasLoad = nil
        load?.action()
    }

    private func prepareNoteOverlays(allowCancellationRetry: Bool) {
        guard isCanvasFeatureActive, let appState, appState.noteCatalogStore.hasLoaded else { return }
        if let metadata = noteOverlayProjection.cachedMetadata(using: appState) {
            noteOverlayPreparationToken = UUID()
            noteOverlayPreparationTask?.cancel()
            noteOverlayPreparationTask = nil
            noteOverlayRefreshRequested = false
            publishNoteOverlays(metadata)
            return
        }
        guard noteOverlayPreparationTask == nil else {
            noteOverlayRefreshRequested = true
            return
        }

        let token = UUID()
        noteOverlayPreparationToken = token
        noteOverlayPreparationTask = Task { [weak self, weak appState] in
            guard let self, let appState else { return }
            do {
                let metadata = try await self.noteOverlayProjection.prepare(using: appState)
                guard self.isCanvasFeatureActive, self.noteOverlayPreparationToken == token else { return }
                self.noteOverlayPreparationTask = nil
                let needsRefresh = self.noteOverlayRefreshRequested
                self.noteOverlayRefreshRequested = false
                self.objectWillChange.send()
                self.publishNoteOverlays(metadata)
                if needsRefresh { self.prepareNoteOverlays(allowCancellationRetry: true) }
            } catch {
                guard self.noteOverlayPreparationToken == token else { return }
                self.noteOverlayPreparationTask = nil
                let requestedRefresh = self.noteOverlayRefreshRequested
                self.noteOverlayRefreshRequested = false
                if requestedRefresh || (allowCancellationRetry && error is CancellationError) {
                    self.prepareNoteOverlays(allowCancellationRetry: false)
                }
            }
        }
    }

    public func notifyNativeNoteTitleOrMetricsChanged(noteId: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            canvasController.updateNoteTitleFromNative(noteId: noteId, newTitle: trimmed)
        }
        pushAllNoteMetadataOverlays()
    }

    // MARK: - Wire Canvas -> Native Bridge Events

    private func wireCanvasControllerCallbacks() {
        canvasController.makeSnapshotFailureReporter = { [weak self] diagramId, lifetime in
            let persistenceEpoch = self?.snapshotPersistenceEpoch
            return { [weak self] in
                guard let self, let persistenceEpoch,
                      self.snapshotPersistenceEpoch == persistenceEpoch,
                      !self.confirmedDeletedDiagramIds.contains(diagramId) else { return }
                if self.unconfirmedSnapshotLifetimes[diagramId] == nil {
                    self.unconfirmedSnapshotLifetimes[diagramId] = lifetime
                }
            }
        }
        canvasController.onCanvasActivityChanged = { [weak self] active in
            guard let self else { return }
            self.isCanvasFeatureActive = active
            if active {
                self.pushAllNoteMetadataOverlays()
            } else {
                self.releaseNoteOverlayProjection()
            }
        }
        canvasController.$selectedNoteId
            .removeDuplicates()
            .sink { [weak self] nextNoteId in
                guard let self, self.followCanvasSelection, let nextNoteId else { return }
                guard self.containsActiveNote(id: nextNoteId) else { return }
                if self.splitStudioNoteId != nextNoteId {
                    self.splitStudioNoteId = nextNoteId
                }
            }
            .store(in: &cancellables)

        canvasController.onNodesCreated = { [weak self] createdEvents in
            guard let self, let appState = self.appState else { return }
            let requiredIds = createdEvents.map(\.noteId) + createdEvents.compactMap(\.clonedFromNoteId)
            guard let knownNotes = try? self.existingNotesForCanvasEvents(ids: requiredIds) else { return }
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
            var lastCreatedNoteId: UUID?

            for ev in createdEvents {
                if let existing = knownNotes[ev.noteId] {
                    if !existing.isDeleted { lastCreatedNoteId = ev.noteId }
                    continue
                }
                let initialTitle = ev.plainTitle.isEmpty ? L10n.t("新节点", "New Node") : ev.plainTitle
                var bodyText = ""
                if let sourceId = ev.clonedFromNoteId,
                   let sourceNote = knownNotes[sourceId],
                   !sourceNote.isDeleted,
                   !sourceNote.isLocked {
                    bodyText = sourceNote.snippet
                }
                if let savedId = appState.createNoteWithExplicitId(
                    id: ev.noteId,
                    title: initialTitle,
                    bodyText: bodyText,
                    inFolder: targetFolderId
                ) {
                    self.autoSpawnedNoteIds.insert(savedId)
                    lastCreatedNoteId = savedId
                }
            }

            appState.reloadAll()
            self.pushAllNoteMetadataOverlays()
            if let lastCreatedNoteId {
                if self.followCanvasSelection || self.splitStudioNoteId == nil {
                    self.splitStudioNoteId = lastCreatedNoteId
                }
            }
        }

        canvasController.onNodesRestored = { [weak self] restoredEvents in
            guard let self, let appState = self.appState else { return }
            let requiredIds = restoredEvents.map(\.noteId).filter { !self.permanentlyDeletedNoteIds.contains($0) }
            let knownNotes: [UUID: Note]
            do {
                knownNotes = try self.existingNotesForCanvasEvents(ids: requiredIds)
            } catch {
                let purgedIds = restoredEvents.map(\.noteId).filter { self.permanentlyDeletedNoteIds.contains($0) }
                if !purgedIds.isEmpty { self.canvasController.unbindNotesFromAllPages(purgedIds) }
                return
            }
            var didMutate = false
            var purgedToUnbind: [UUID] = []
            var lockedRestoredIds: [UUID] = []
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()

            for ev in restoredEvents {
                if self.permanentlyDeletedNoteIds.contains(ev.noteId) {
                    purgedToUnbind.append(ev.noteId)
                    continue
                }
                if let existing = knownNotes[ev.noteId] {
                    if existing.isDeleted {
                        appState.restoreNoteSilently(noteId: ev.noteId)
                        didMutate = true
                    }
                    let latest = appState.cachedNoteBody(for: ev.noteId) ?? appState.effectiveNoteBodyForFeature(existing)
                    if appState.isNoteRedactedLocked(latest) {
                        lockedRestoredIds.append(ev.noteId)
                    }
                } else {
                    let initialTitle = ev.plainTitle.isEmpty ? L10n.t("已恢复节点", "Restored Node") : ev.plainTitle
                    if appState.createNoteWithExplicitId(
                        id: ev.noteId,
                        title: initialTitle,
                        bodyText: "",
                        inFolder: targetFolderId
                    ) != nil {
                        didMutate = true
                    }
                }
            }
            if !purgedToUnbind.isEmpty {
                self.canvasController.unbindNotesFromAllPages(purgedToUnbind)
            }
            if !lockedRestoredIds.isEmpty {
                self.redactLockedNotesEverywhere(lockedRestoredIds)
            }
            if didMutate {
                appState.reloadAll()
                self.pushAllNoteMetadataOverlays()
            }
        }

        canvasController.onNodesRenamed = { [weak self] renamedEvents in
            guard let self, let appState = self.appState else { return }
            guard let knownNotes = try? self.existingNotesForCanvasEvents(ids: renamedEvents.map(\.noteId)) else { return }
            for ev in renamedEvents {
                let targetTitle = ev.plainTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !targetTitle.isEmpty else { continue }
                if self.isDetachedPadNote(ev.noteId) {
                    self.renameDetachedPadNote(id: ev.noteId, newTitle: targetTitle)
                } else if let stored = appState.cachedNoteBody(for: ev.noteId) ?? knownNotes[ev.noteId] {
                    let existing = appState.effectiveNoteBodyForFeature(stored)
                    if !existing.isDeleted,
                       appState.isNoteUnlocked(ev.noteId),
                       existing.title != targetTitle {
                        appState.renameNoteForDiagram(noteId: ev.noteId, newTitle: targetTitle)
                    }
                }
            }
            self.pushAllNoteMetadataOverlays()
        }

        canvasController.onNodesRemovedFromDiagram = { [weak self] _, unreferencedNoteIds in
            guard let self, let appState = self.appState else { return }
            // Only soft-delete empty auto-spawned stub notes so rich user notes are NEVER accidentally lost!
            let candidateIds = unreferencedNoteIds.filter { self.autoSpawnedNoteIds.contains($0) }
            guard let knownNotes = try? self.existingNotesForCanvasEvents(ids: candidateIds) else { return }
            var trashedAny = false
            for nid in unreferencedNoteIds {
                guard self.autoSpawnedNoteIds.contains(nid),
                      let candidate = knownNotes[nid],
                      !candidate.isDeleted,
                      !candidate.isLocked else {
                    continue
                }
                let isStillEmptyStub = candidate.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !candidate.hasChecklist
                    && !candidate.hasTables
                    && !candidate.hasSketches
                    && !candidate.hasAttachments
                    && !candidate.hasMath
                if isStillEmptyStub {
                    appState.softDeleteNoteSilently(noteId: nid)
                    trashedAny = true
                }
            }
            if trashedAny {
                appState.reloadAll()
                self.pushAllNoteMetadataOverlays()
            }
        }

        canvasController.onDiagramSnapshot = { [weak self] snapshot in
            try? self?.persistCanvasSnapshot(snapshot)
        }

        canvasController.onOpenNoteInSplitStudio = { [weak self] noteId, _ in
            guard let self, self.containsActiveNote(id: noteId) else { return }
            self.splitStudioNoteId = noteId
            withAnimation(AexusMotion.panelSpring) {
                self.isSplitStudioVisible = true
            }
        }

        canvasController.onOpenBoundNote = { [weak self] event in
            self?.openFloatingNoteWindow(
                noteId: event.noteId,
                cellId: event.cellId,
                shapeLabel: event.shapeLabel
            )
        }

        canvasController.onJumpToFullNoteEditor = { [weak self] noteId in
            self?.jumpToBoundNoteFromActiveCanvas(noteId: noteId)
        }

        canvasController.onRequestProjectNoteSpec = { [weak self] noteId, cellId in
            self?.projectNoteSpecToCanvasCell(noteId: noteId, cellId: cellId)
        }

        canvasController.onExpandNoteOutlineDownstream = { [weak self] noteId, cellId in
            self?.expandNoteOutlineDownstreamOnCanvas(noteId: noteId, cellId: cellId)
        }

        canvasController.onRequestPickExistingNoteForCell = { [weak self] cellId, title in
            guard let self else { return }
            self.pendingCellIdForBinding = cellId
            self.pendingCellTitleForBinding = title
            self.isNotePickerPresented = true
        }

        canvasController.onSaveExportedFile = { [weak self] exportEvent in
            self?.saveExportedDiagramPayload(exportEvent)
        }

        canvasController.onManualSaveFeedback = { [weak self] in
            self?.appState?.showToast(
                L10n.t("已保存节点流图与关联笔记", "Saved Node Flow & bound notes"),
                icon: "checkmark.circle.fill"
            )
        }
    }

    private func saveExportedDiagramPayload(_ event: DrawioExportFileEvent) {
        let ext = event.format.lowercased()
        let baseTitle = activeDiagram?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? L10n.t("节点流图", "NodeFlow")
        let safeDefaultName: String
        if event.filename.isEmpty || event.filename.hasPrefix("diagram.") {
            safeDefaultName = "\(baseTitle).\(ext)"
        } else {
            safeDefaultName = event.filename
        }

        let contentType: UTType
        switch ext {
        case "svg": contentType = .svg
        case "png": contentType = .png
        case "jpg", "jpeg": contentType = .jpeg
        case "pdf": contentType = .pdf
        case "html", "htm": contentType = .html
        default:
            contentType = UTType(filenameExtension: "drawio") ?? .xml
        }

        guard let saveURL = WindowManager.shared.chooseSaveLocation(
            title: L10n.t("导出节点流图", "Export Node Flow"),
            defaultFilename: safeDefaultName,
            allowedContentTypes: [contentType]
        ) else { return }

        do {
            if event.isBase64 {
                guard let decoded = Data(base64Encoded: event.rawDataString, options: .ignoreUnknownCharacters) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try decoded.write(to: saveURL, options: .atomic)
            } else {
                try event.rawDataString.write(to: saveURL, atomically: true, encoding: .utf8)
            }
            appState?.showToast(
                L10n.t("已导出 \(saveURL.lastPathComponent)", "Exported \(saveURL.lastPathComponent)"),
                icon: "square.and.arrow.up"
            )
        } catch {
            appState?.showToast(
                L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
        }
    }
}
