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
    public let repository: DrawioRepository?; public let canvasController = DrawioCanvasController()
    public let splitEditorCommandController = EditorCommandController(); public weak var appState: AppState?
    @Published public private(set) var diagrams: [DrawioDiagram] = []; @Published public var padFolders: [DrawioFolder] = []
    @Published public var activeDiagramId: UUID? = nil; @Published public private(set) var activeDiagramBindings: [DrawioNodeBinding] = []
    @Published public private(set) var allBindings: [DrawioNodeBinding] = []; let canvasSearchIndex = CanvasSearch.DrawioIndex()
    @Published public var isSplitStudioVisible = false; @Published public var followCanvasSelection = true
    @Published public var splitStudioNoteId: UUID? = nil; public weak var splitStudioHostView: NSView? = nil
    @Published public var floatingNoteWindow: DrawioFloatingNoteWindowTarget? = nil; public let floatingEditorCommandController = EditorCommandController()
    @Published public var detachedNotesCache: [UUID: DrawioDetachedNote] = [:]
    var pendingDetachedSaveTasks: [UUID: Task<Void, Never>] = [:]; var dirtyDetachedNoteIds: Set<UUID> = []
    @Published public var isTemplateGalleryPresented = false; @Published public var isNotePickerPresented = false
    @Published public var pendingCellIdForBinding: String? = nil; @Published public var pendingCellTitleForBinding = ""
    @Published public private(set) var hasMountedWorkspace = false; public private(set) var isBootstrapped = false
    private var autoSpawnedNoteIds: Set<UUID> = []; private var permanentlyDeletedNoteIds: Set<UUID> = []
    private var previousDirectedEdgesByDiagram: [UUID: Set<DrawioNotePair>] = [:]; private var failedDiagramSnapshots: [UUID: DrawioSnapshotEvent] = [:]
    private var confirmedDeletedDiagramIds: Set<UUID> = []; private var unconfirmedSnapshotLifetimes: [UUID: UUID] = [:]
    private var isAwaitingCheckedSnapshotFlush = false; private var snapshotPersistenceEpoch = UUID()
    private let noteOverlayProjection = DrawioNoteOverlayProjection(); private var isCanvasFeatureActive = false
    private var noteOverlayPreparationTask: Task<Void, Never>?; private var noteOverlayPreparationToken = UUID()
    private var noteOverlayRefreshRequested = false; private var pendingCanvasLoad: PendingCanvasLoad?
    private var cancellables: Set<AnyCancellable> = []

    private struct PendingCanvasLoad { let diagramID: UUID; let action: @MainActor () -> Void }
    private static func notePairs(from edges: [DrawioDirectedNoteEdge]) -> Set<DrawioNotePair> { Set(edges.map(DrawioNotePair.init)) }
    public func markWorkspaceMounted() { if !hasMountedWorkspace { hasMountedWorkspace = true } }
    public init(database: DatabaseManager?) { self.repository = database.map { DrawioRepository(database: $0) }; wireCanvasControllerCallbacks() }
    public var activeDiagram: DrawioDiagram? { activeDiagramId.flatMap { id in diagrams.first(where: { $0.id == id }) } ?? diagrams.first }

    /// Returns the non-deleted `Note` for `id`, filtering out soft-deleted Recently Deleted notes.
    public func activeNote(for id: UUID) -> Note? {
        guard let appState, let note = appState.cachedNoteBody(for: id) ?? noteOverlayProjection.cachedNote(using: appState, id: id), !note.isDeleted else { return nil }
        return note
    }
    public func containsActiveNote(id: UUID) -> Bool {
        isDetachedPadNote(id) || (appState?.referenceNoteSummary(for: id).map { !$0.isDeleted } ?? false)
    }
    public var liveActiveDiagramBindings: [DrawioNodeBinding] {
        activeDiagramBindings.filter { b in appState.map { $0.referenceNoteSummary(for: b.noteId).map { !$0.isDeleted } ?? false } ?? true }
    }
    public var resolvedEffectiveSplitNoteId: UUID? {
        func valid(_ id: UUID?) -> UUID? { id.flatMap { containsActiveNote(id: $0) ? $0 : nil } }
        if followCanvasSelection, let sel = valid(canvasController.selectedNoteId) { return sel }
        return valid(splitStudioNoteId) ?? valid(canvasController.selectedNoteId) ?? liveActiveDiagramBindings.first?.noteId ?? valid(appState?.selectedNoteId)
    }
    public var isResponderInsideSplitStudio: Bool {
        guard isSplitStudioVisible, let host = splitStudioHostView, !host.isHiddenOrHasHiddenAncestor, let r = host.window?.firstResponder else { return false }
        if let tv = r as? NSTextView, tv.isFieldEditor, let dv = tv.delegate as? NSView { return dv === host || dv.isDescendant(of: host) }
        return (r as? NSView).map { $0 === host || $0.isDescendant(of: host) } ?? false
    }
    public func presentNotePickerForSelectedCell() {
        guard canvasController.isSelectedVertex, let id = canvasController.selectedCellId else { return }
        pendingCellIdForBinding = id; pendingCellTitleForBinding = canvasController.selectedCellTitle; isNotePickerPresented = true
    }
    private var resolvedDarkAppearance: Bool {
        if let appState { switch appState.settings.appearance { case .dark: return true; case .light: return false; case .system: break } }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    public func jumpToBoundNoteFromActiveCanvas(noteId: UUID, diagramId: UUID? = nil, cellId: String? = nil, shapeLabel: String? = nil) {
        guard let appState, let summary = appState.referenceNoteSummary(for: noteId), !summary.isDeleted else {
            appState?.showToast(L10n.t("未找到绑定的笔记", "Bound note not found"), icon: "exclamationmark.triangle.fill", isError: true); return
        }
        canvasController.flushSnapshotNow()
        let resolvedDiagramId = diagramId ?? activeDiagram?.id ?? canvasController.activeDiagramId
        let resolvedDiagramTitle = resolvedDiagramId.flatMap { id in diagrams.first(where: { $0.id == id })?.title }
            ?? activeDiagram?.title ?? L10n.t("节点流图", "Node Flow")
        let trimmedLabel = (shapeLabel ?? canvasController.selectedCellTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let noteTitle = appState.liveNoteTitle(for: noteId) ?? summary.title
        let resolvedShapeLabel = trimmedLabel.isEmpty ? (noteTitle.isEmpty ? L10n.t("未命名节点", "Untitled Node") : noteTitle) : trimmedLabel
        if let resolvedDiagramId {
            appState.jumpToNoteFromNodeFlow(noteId: noteId, diagramId: resolvedDiagramId, diagramTitle: resolvedDiagramTitle,
                                            cellId: cellId ?? canvasController.selectedCellId ?? "", shapeLabel: resolvedShapeLabel)
        } else { appState.navigateToNote(id: noteId) }
    }

    public func focusAndSelectCell(diagramId: UUID, cellId: String, pageId: String? = nil, isDark: Bool? = nil) {
        bootstrapIfNeeded()
        let effectiveDark = isDark ?? resolvedDarkAppearance
        let resolvedPageId = pageId ?? allBindings.first(where: { $0.diagramId == diagramId && $0.cellId == cellId })?.pageId
        if activeDiagramId != diagramId { activeDiagramId = diagramId }
        refreshActiveDiagramBindings()
        performAfterNoteOverlaysReady(for: diagramId) { [weak self] in
            guard let self, self.activeDiagramId == diagramId else { return }
            if self.canvasController.isEngineReady && self.canvasController.activeDiagramId == diagramId {
                self.canvasController.focusAndSelectCell(cellId: cellId, pageId: resolvedPageId, haloDurationMs: 820)
            } else if let target = self.diagrams.first(where: { $0.id == diagramId }) {
                let spotlight = resolvedPageId.map { DrawioSpotlightTarget(diagramId: diagramId, pageId: $0, cellId: cellId) }
                self.canvasController.loadDiagram(self.diagramForCanvasLoad(target), darkMode: effectiveDark, spotlight: spotlight,
                                                  autoBindImportedVertices: false, focusCellId: cellId, haloDurationMs: 820)
            }
        }
    }

    public func bindCellToExistingNote(cellId: String?, noteId: UUID) {
        guard let appState, let summary = appState.referenceNoteSummary(for: noteId), !summary.isDeleted else { return }
        let formatted = LaTeXDisplayFormatter.formatForDisplay(appState.liveNoteTitle(for: noteId) ?? summary.title)
        let displayTitle = formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("无标题笔记", "Untitled Note") : formatted
        pushAllNoteMetadataOverlays()
        canvasController.bindCellToExistingNote(cellId: cellId ?? canvasController.selectedCellId, noteId: noteId, noteTitle: displayTitle)
        splitStudioNoteId = noteId
        appState.showToast(L10n.t("已绑定笔记「\(displayTitle)」", "Bound to note \"\(displayTitle)\""), icon: "link")
    }

    @discardableResult
    public func createAndBindNewNoteForCell(cellId: String?, customTitle: String? = nil) -> UUID? {
        guard let appState else { return nil }
        let trimmedCustom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedShape = canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = !trimmedCustom.isEmpty ? trimmedCustom : (!trimmedShape.isEmpty ? trimmedShape : L10n.t("新节点笔记", "New Node Note"))
        let folderId = activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
        guard let savedId = appState.createNoteWithExplicitId(id: UUID(), title: title, bodyText: "", inFolder: folderId) else { return nil }
        autoSpawnedNoteIds.insert(savedId); appState.reloadAll(); pushAllNoteMetadataOverlays()
        canvasController.bindCellToExistingNote(cellId: cellId ?? canvasController.selectedCellId, noteId: savedId, noteTitle: title)
        splitStudioNoteId = savedId
        appState.showToast(L10n.t("已新建并绑定笔记「\(title)」", "Created & bound note \"\(title)\""), icon: "link.badge.plus")
        return savedId
    }

    public func unbindCell(cellId: String? = nil) {
        canvasController.unbindCell(cellId: cellId ?? canvasController.selectedCellId)
        appState?.showToast(L10n.t("已解除笔记绑定（原笔记已保留）", "Unbound note (note preserved)"), icon: "link.badge.minus")
    }

    // MARK: - Checked Snapshot Persistence

    public func flushSnapshotForTermination(completion: @escaping (Result<Void, Error>) -> Void) {
        guard !isAwaitingCheckedSnapshotFlush else { completion(.failure(DrawioSnapshotFlushError.flushAlreadyInProgress)); return }
        isAwaitingCheckedSnapshotFlush = true
        let requestedDiagramId = canvasController.activeDiagramId, persistenceEpoch = snapshotPersistenceEpoch
        let canvasLifetime = canvasController.snapshotLifecycleIdentifier
        var receivedSnapshot = false
        canvasController.flushSnapshotChecked(
            consumeSnapshot: { [weak self] snapshot in
                guard let self else { throw DrawioSnapshotFlushError.persistenceUnavailable }
                guard self.snapshotPersistenceEpoch == persistenceEpoch else { throw DrawioSnapshotFlushError.canvasChanged }
                receivedSnapshot = true
                try self.persistCanvasSnapshot(snapshot)
                self.failedDiagramSnapshots.removeValue(forKey: snapshot.diagramId)
                if self.unconfirmedSnapshotLifetimes[snapshot.diagramId] == canvasLifetime {
                    self.unconfirmedSnapshotLifetimes.removeValue(forKey: snapshot.diagramId)
                }
            },
            completion: { [weak self] result in
                guard let self else { completion(.failure(DrawioSnapshotFlushError.persistenceUnavailable)); return }
                self.isAwaitingCheckedSnapshotFlush = false
                guard self.snapshotPersistenceEpoch == persistenceEpoch else { completion(.failure(DrawioSnapshotFlushError.canvasChanged)); return }
                switch result {
                case .failure(let error):
                    if !receivedSnapshot, Self.captureMayBeUnconfirmed(error), let requestedDiagramId,
                       self.unconfirmedSnapshotLifetimes[requestedDiagramId] == nil {
                        self.unconfirmedSnapshotLifetimes[requestedDiagramId] = canvasLifetime
                    }
                    completion(.failure(error))
                case .success:
                    let unresolved = Set(self.failedDiagramSnapshots.keys).union(self.unconfirmedSnapshotLifetimes.keys)
                    completion(unresolved.isEmpty ? .success(()) : .failure(DrawioSnapshotFlushError.unresolvedSnapshots(unresolved.count)))
                }
            }
        )
    }

    private func persistCanvasSnapshot(_ snapshot: DrawioSnapshotEvent) throws {
        guard !confirmedDeletedDiagramIds.contains(snapshot.diagramId) else { throw DrawioSnapshotFlushError.canvasChanged }
        guard let repository else {
            failedDiagramSnapshots[snapshot.diagramId] = snapshot; canvasController.restoreSnapshotDirty(diagramId: snapshot.diagramId)
            throw DrawioSnapshotFlushError.persistenceUnavailable
        }
        do {
            try repository.saveDiagramSnapshotAndBindingsChecked(
                diagramId: snapshot.diagramId, xmlContent: snapshot.xmlContent, svgPreview: snapshot.svgPreview,
                nodeCount: snapshot.nodeCount, edgeCount: snapshot.edgeCount, pageCount: snapshot.pageCount, bindings: snapshot.bindings
            )
        } catch {
            failedDiagramSnapshots[snapshot.diagramId] = snapshot; canvasController.restoreSnapshotDirty(diagramId: snapshot.diagramId); throw error
        }
        canvasController.acknowledgeSnapshotPersistence(diagramId: snapshot.diagramId)
        if let diag = diagrams.first(where: { $0.id == snapshot.diagramId }), diag.syncEdgesToNoteLinks, let appState {
            let nextSet = Self.notePairs(from: snapshot.directedEdges)
            let prevSet = previousDirectedEdgesByDiagram[snapshot.diagramId] ?? Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: diag.xmlContent))
            previousDirectedEdgesByDiagram[snapshot.diagramId] = nextSet
            for pair in nextSet.subtracting(prevSet) { appState.connectNotesSilently(sourceId: pair.sourceNoteId, targetId: pair.targetNoteId) }
            for pair in prevSet.subtracting(nextSet) {
                let elsewhere = diagrams.contains { other in
                    guard other.id != snapshot.diagramId && other.syncEdgesToNoteLinks else { return false }
                    let otherPairs = previousDirectedEdgesByDiagram[other.id] ?? Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: other.xmlContent))
                    return otherPairs.contains(pair)
                }
                if !elsewhere { appState.disconnectNotesSilently(sourceId: pair.sourceNoteId, targetId: pair.targetNoteId) }
            }
        }
        reloadDiagramsAndBindings(); appState?.refreshActiveNoteContext()
        failedDiagramSnapshots.removeValue(forKey: snapshot.diagramId)
    }

    private static func captureMayBeUnconfirmed(_ error: Error) -> Bool {
        guard let failure = error as? DrawioSnapshotFlushError else { return true }
        switch failure { case .timedOut, .malformedSnapshot, .captureUnconfirmed: return true; default: return false }
    }

    private func diagramForCanvasLoad(_ stored: DrawioDiagram) -> DrawioDiagram {
        guard let failed = failedDiagramSnapshots[stored.id] else { return stored }
        var recovered = stored; recovered.xmlContent = failed.xmlContent
        if let preview = failed.svgPreview { recovered.svgPreview = preview }
        recovered.nodeCount = failed.nodeCount; recovered.edgeCount = failed.edgeCount; recovered.pageCount = failed.pageCount
        return recovered
    }

    public func invalidateSnapshotsAfterStoreReplacement() {
        snapshotPersistenceEpoch = UUID(); canvasController.invalidateSnapshotCapturesAfterStoreReplacement()
        failedDiagramSnapshots.removeAll(); unconfirmedSnapshotLifetimes.removeAll(); confirmedDeletedDiagramIds.removeAll()
        releaseNoteOverlayProjection(); pendingCanvasLoad = nil
    }

    func acknowledgeDiagramReplacement(id: UUID) {
        snapshotPersistenceEpoch = UUID(); confirmedDeletedDiagramIds.remove(id)
        failedDiagramSnapshots.removeValue(forKey: id); unconfirmedSnapshotLifetimes.removeValue(forKey: id)
    }

    // MARK: - Bootstrap & Reload

    private func redactCurrentlyLockedNotes() {
        guard let appState else { return }
        let lockedIds = (appState.activeNoteSummaries + appState.recentlyDeletedNoteSummaries)
            .filter { $0.isLocked && !appState.isNoteUnlocked($0.id) }.map(\.id)
        if !lockedIds.isEmpty { try? repository?.redactLockedNotesInAllDiagrams(noteIds: lockedIds) }
    }

    public func bootstrapIfNeeded() {
        guard !isBootstrapped else { return }
        isBootstrapped = true; redactCurrentlyLockedNotes(); reloadDiagramsAndBindings()
        if diagrams.isEmpty, let repository,
           let seeded = try? repository.createDiagram(title: L10n.t("节点流图画布", "Node Flow Blueprint"), icon: "flowchart",
                                                      accentHex: "#F08705", autoBindNewNodes: false, syncEdgesToNoteLinks: false) {
            diagrams = [seeded]; activeDiagramId = seeded.id
        } else if activeDiagramId == nil { activeDiagramId = diagrams.first?.id }
        refreshActiveDiagramBindings()
    }

    public func resetAfterBackupRestore(isDark: Bool) {
        invalidateSnapshotsAfterStoreReplacement(); autoSpawnedNoteIds.removeAll()
        permanentlyDeletedNoteIds.removeAll(); previousDirectedEdgesByDiagram.removeAll()
        redactCurrentlyLockedNotes(); reloadDiagramsAndBindings()
        if let restored = activeDiagram { selectDiagram(id: restored.id, isDark: isDark, forceReload: true, skipPreFlush: true) }
    }

    public func reloadDiagramsAndBindings() {
        guard let repository else { return }
        reloadPadFolders()
        if var fetched = try? repository.fetchAllDiagrams() {
            for idx in fetched.indices {
                if let c = DrawioRepository.countXMLVerticesAndEdges(in: fetched[idx].xmlContent),
                   (c.nodes > 0 || c.edges > 0), (c.nodes != fetched[idx].nodeCount || c.edges != fetched[idx].edgeCount) {
                    fetched[idx].nodeCount = c.nodes; fetched[idx].edgeCount = c.edges
                    try? repository.updateCachedMetrics(diagramId: fetched[idx].id, nodeCount: c.nodes, edgeCount: c.edges)
                }
            }
            if diagrams != fetched { diagrams = fetched }
            for d in fetched where previousDirectedEdgesByDiagram[d.id] == nil {
                previousDirectedEdgesByDiagram[d.id] = Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: d.xmlContent))
            }
        }
        if let fetchedBindings = try? repository.fetchAllBindings(), allBindings != fetchedBindings { allBindings = fetchedBindings }
        if activeDiagramId == nil || !diagrams.contains(where: { $0.id == activeDiagramId }) { activeDiagramId = diagrams.first?.id }
        refreshActiveDiagramBindings()
    }

    private func refreshActiveDiagramBindings() {
        guard let activeId = activeDiagram?.id else { if !activeDiagramBindings.isEmpty { activeDiagramBindings = [] }; return }
        let filtered = allBindings.filter { $0.diagramId == activeId }
        if activeDiagramBindings != filtered { activeDiagramBindings = filtered }
    }

    public func backlinks(forNote noteId: UUID) -> [DrawioNoteBacklink] {
        (try? repository?.fetchDiagramBacklinks(forNote: noteId)) ?? []
    }

    // MARK: - Diagram Selection & CRUD

    public func selectDiagram(
        id: UUID, isDark: Bool, spotlight: DrawioSpotlightTarget? = nil,
        autoBindImportedVertices: Bool = false, forceReload: Bool = false, skipPreFlush: Bool = false
    ) {
        if !skipPreFlush, let currentLoadedId = canvasController.activeDiagramId, currentLoadedId != id { canvasController.flushSnapshotNow() }
        if activeDiagramId != id { activeDiagramId = id }
        refreshActiveDiagramBindings()
        guard let target = diagrams.first(where: { $0.id == id }) else { return }
        if previousDirectedEdgesByDiagram[target.id] == nil {
            previousDirectedEdgesByDiagram[target.id] = Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: target.xmlContent))
        }
        performAfterNoteOverlaysReady(for: id) { [weak self] in
            guard let self, self.activeDiagramId == id, let cur = self.diagrams.first(where: { $0.id == id }) else { return }
            if !forceReload && !autoBindImportedVertices && self.canvasController.isEngineReady && self.canvasController.activeDiagramId == id {
                self.canvasController.pushPreferences(autoBindNewNodes: cur.autoBindNewNodes, darkMode: isDark)
                if let sp = spotlight, sp.diagramId == id {
                    self.canvasController.spotlight(pageId: sp.pageId, cellId: sp.cellId, noteId: sp.noteId, preferReadableZoom: sp.pageId != nil && sp.cellId != nil)
                }
            } else {
                self.canvasController.loadDiagram(self.diagramForCanvasLoad(cur), darkMode: isDark, spotlight: spotlight, autoBindImportedVertices: autoBindImportedVertices)
            }
        }
        if let spotlightNoteId = spotlight?.noteId, containsActiveNote(id: spotlightNoteId) {
            splitStudioNoteId = spotlightNoteId; isSplitStudioVisible = true
        } else if isSplitStudioVisible, followCanvasSelection, let sp = spotlight, sp.diagramId == id,
                  let pageId = sp.pageId, let cellId = sp.cellId,
                  !activeDiagramBindings.contains(where: { $0.pageId == pageId && $0.cellId == cellId && containsActiveNote(id: $0.noteId) }) {
            isSplitStudioVisible = false
        } else if splitStudioNoteId.map({ !containsActiveNote(id: $0) }) ?? true {
            let fallback = appState?.selectedNoteId.flatMap { containsActiveNote(id: $0) ? $0 : nil }
            splitStudioNoteId = liveActiveDiagramBindings.first?.noteId ?? fallback
        }
    }

    @discardableResult
    public func createBlankDiagram(title: String = "", folderId: UUID? = nil, isDark: Bool = false) -> DrawioDiagram? {
        guard let repository else { return nil }
        canvasController.flushSnapshotNow()
        let effectiveTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("新建节点流图", "New Node Flow") : title
        do {
            let created = try repository.createDiagram(title: effectiveTitle, folderId: folderId, icon: "square.on.circle",
                                                       accentHex: "#F08705", autoBindNewNodes: false, syncEdgesToNoteLinks: false)
            reloadDiagramsAndBindings(); selectDiagram(id: created.id, isDark: isDark)
            appState?.showToast(L10n.t("已创建节点流图「\(created.title)」", "Created Node Flow \"\(created.title)\""), icon: "square.on.circle")
            return created
        } catch {
            appState?.showToast(L10n.t("创建节点流图失败：\(error.localizedDescription)", "Could not create Node Flow: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    private func saveCompiledDiagram(
        repository: DrawioRepository, title: String, folderId: UUID?, pageName: String,
        xml: String, rawBindings: [(cellId: String, label: String, noteId: UUID)], edgeCount: Int,
        icon: String, accentHex: String, autoBindNewNodes: Bool = true, syncEdgesToNoteLinks: Bool = true, minNodeCount: Int = 0
    ) throws -> (diagram: DrawioDiagram, bindings: [DrawioNodeBinding], edges: [DrawioDirectedNoteEdge]) {
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: xml)
        var created = try repository.createDiagram(
            title: title, folderId: folderId, xmlContent: xml, svgPreview: previewSVG,
            icon: icon, accentHex: accentHex, autoBindNewNodes: autoBindNewNodes, syncEdgesToNoteLinks: syncEdgesToNoteLinks
        )
        let bindings = rawBindings.map {
            DrawioNodeBinding(diagramId: created.id, pageId: "page-1", pageName: pageName, cellId: $0.cellId, cellLabel: $0.label, noteId: $0.noteId)
        }
        let nodeCount = max(minNodeCount, max(created.nodeCount, bindings.count))
        created.nodeCount = nodeCount; created.edgeCount = edgeCount
        try repository.saveDiagramSnapshotAndBindings(
            diagramId: created.id, xmlContent: xml, svgPreview: previewSVG,
            nodeCount: nodeCount, edgeCount: edgeCount, pageCount: 1, bindings: bindings
        )
        let edges = DrawioCompilerEngine.extractDirectedEdges(fromXML: xml)
        previousDirectedEdgesByDiagram[created.id] = Self.notePairs(from: edges)
        return (created, bindings, edges)
    }

    @discardableResult
    public func createDiagramFromTemplate(_ template: DrawioBuiltInTemplate, createLinkedNotes: Bool = true, isDark: Bool = false) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        if template == .blankCanvas { return createBlankDiagram(title: L10n.t("未命名节点流图", "Untitled Node Flow"), isDark: isDark) }
        canvasController.flushSnapshotNow()
        let folderId = appState.resolvedCreationFolderId()
        var createdNoteIds: [UUID] = []
        let compiled = DrawioCompilerEngine.buildTemplateXML(template: template) { moduleTitle, defaultBody in
            guard createLinkedNotes else { return nil }
            let noteId = appState.createNoteWithExplicitId(id: UUID(), title: moduleTitle, bodyText: defaultBody, inFolder: folderId)
            if let noteId { createdNoteIds.append(noteId) }
            return noteId
        }
        do {
            let saved = try saveCompiledDiagram(
                repository: repository, title: template.title, folderId: folderId, pageName: template.title,
                xml: compiled.xml, rawBindings: compiled.bindings.map { ($0.cellId, $0.label, $0.noteId) },
                edgeCount: compiled.edgeCount, icon: template.icon, accentHex: template.accentHex,
                autoBindNewNodes: false, syncEdgesToNoteLinks: false
            )
            appState.reloadAll()
            if createLinkedNotes { for e in saved.edges { appState.connectNotesSilently(sourceId: e.sourceNoteId, targetId: e.targetNoteId) } }
            reloadDiagramsAndBindings(); selectDiagram(id: saved.diagram.id, isDark: isDark)
            if let firstNote = createdNoteIds.first { splitStudioNoteId = firstNote }
            appState.showToast(L10n.t("已创建「\(template.title)」并关联 \(createdNoteIds.count) 篇笔记", "Created \"\(template.title)\" with \(createdNoteIds.count) linked notes"), icon: "sparkles")
            return saved.diagram
        } catch {
            appState.showToast(L10n.t("模板创建失败：\(error.localizedDescription)", "Template creation failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    @discardableResult
    private func mutateDiagram(id: UUID, _ mutate: (inout DrawioDiagram) -> Bool) -> DrawioDiagram? {
        guard let repository, var target = diagrams.first(where: { $0.id == id }), mutate(&target) else { return nil }
        guard (try? repository.saveDiagram(target)) != nil else { return nil }
        reloadDiagramsAndBindings()
        return target
    }

    public func renameDiagram(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = mutateDiagram(id: id) { guard trimmed != $0.title else { return false }; $0.title = trimmed; return true }
    }

    public func togglePinDiagram(id: UUID) {
        if let t = mutateDiagram(id: id, { $0.isPinned.toggle(); return true }) {
            appState?.showToast(t.isPinned ? L10n.t("已置顶节点流图", "Pinned Node Flow") : L10n.t("已取消置顶", "Unpinned Node Flow"), icon: t.isPinned ? "pin.fill" : "pin.slash")
        }
    }

    public func toggleAutoBindNewNodes(id: UUID) {
        if let t = mutateDiagram(id: id, { $0.autoBindNewNodes.toggle(); return true }) {
            if activeDiagram?.id == id { canvasController.pushPreferences(autoBindNewNodes: t.autoBindNewNodes) }
            appState?.showToast(t.autoBindNewNodes ? L10n.t("新建形状自动绑定笔记：开启", "Auto-Bind Note on New Shapes: ON")
                                : L10n.t("新建形状自动绑定笔记：关闭", "Auto-Bind Note on New Shapes: OFF"), icon: t.autoBindNewNodes ? "link.badge.plus" : "link")
        }
    }

    public func toggleSyncEdgesToNoteLinks(id: UUID) {
        if let t = mutateDiagram(id: id, { $0.syncEdgesToNoteLinks.toggle(); return true }) {
            appState?.showToast(t.syncEdgesToNoteLinks ? L10n.t("连线自动同步双链：开启", "Edge → Note WikiLink Sync: ON")
                                : L10n.t("连线自动同步双链：关闭", "Edge → Note WikiLink Sync: OFF"), icon: "arrow.triangle.branch")
        }
    }

    public func updateDiagramAppearance(id: UUID, icon: String? = nil, accentHex: String? = nil) {
        _ = mutateDiagram(id: id) { if let icon { $0.icon = icon }; if let accentHex { $0.accentHex = accentHex }; return true }
    }

    public func duplicateDiagram(id: UUID, isDark: Bool) {
        guard repository != nil else { return }
        if canvasController.isEngineReady && canvasController.activeDiagramId == id {
            canvasController.flushSnapshotNow { [weak self] in self?.performDuplicateDiagram(id: id, isDark: isDark) }
        } else { performDuplicateDiagram(id: id, isDark: isDark) }
    }

    private func performDuplicateDiagram(id: UUID, isDark: Bool) {
        guard let copy = try? repository?.duplicateDiagram(id: id) else { return }
        previousDirectedEdgesByDiagram[copy.id] = []
        reloadDiagramsAndBindings(); selectDiagram(id: copy.id, isDark: isDark)
        appState?.showToast(L10n.t("已复制节点流图", "Duplicated Node Flow"), icon: "doc.on.doc")
    }

    public func deleteDiagram(id: UUID, isDark: Bool) {
        guard let repository else { return }
        do {
            try repository.deleteDiagram(id: id)
            acknowledgeDiagramReplacement(id: id); confirmedDeletedDiagramIds.insert(id)
            previousDirectedEdgesByDiagram.removeValue(forKey: id); reloadDiagramsAndBindings()
            if diagrams.isEmpty { _ = createBlankDiagram(title: L10n.t("未命名节点流图", "Untitled Node Flow"), isDark: isDark) }
            else if let nextId = activeDiagram?.id { selectDiagram(id: nextId, isDark: isDark) }
            appState?.refreshActiveNoteContext()
            appState?.showToast(L10n.t("已删除节点流图（关联笔记已保留）", "Deleted Node Flow (linked notes preserved)"), icon: "trash")
        } catch {
            appState?.showToast(L10n.t("删除失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    // MARK: - Bi-Directional Compilers & Local .drawio File Import / Export

    @discardableResult
    public func compileNoteToDiagram(
        note: Note, direction: DrawioFlowDirection = .leftToRight, splitHeadingsIntoSubNotes: Bool = false, isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        guard !note.isDeleted else {
            appState.showToast(L10n.t("无法编译已删除的笔记", "Cannot compile a deleted note in Recently Deleted"), icon: "trash", isError: true); return nil
        }
        guard !note.isLocked || appState.isNoteUnlocked(note.id) else {
            appState.showToast(L10n.t("请先解锁笔记再生成节点流图", "Unlock note before compiling to Node Flow"), icon: "lock.fill", isError: true); return nil
        }
        canvasController.flushSnapshotNow()
        var childNoteIds: [UUID: UUID] = [:]
        if splitHeadingsIntoSubNotes {
            for case .richText(_, let paragraphs) in note.document.segments {
                var skippedTitle = false
                for p in paragraphs {
                    let txt = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !txt.isEmpty else { continue }
                    if !skippedTitle && (p.style == .title || txt.caseInsensitiveCompare(note.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame) {
                        skippedTitle = true; continue
                    }
                    if p.style == .heading || p.style == .subheading,
                       let subId = appState.createNoteWithExplicitId(id: UUID(), title: txt,
                                                                     bodyText: "Sub-module spawned from \"\(note.title.isEmpty ? "Note" : note.title)\".",
                                                                     inFolder: note.folderId) {
                        childNoteIds[p.id] = subId
                    }
                }
            }
            if !childNoteIds.isEmpty {
                appState.reloadAll()
                for subId in childNoteIds.values { appState.connectNotesSilently(sourceId: note.id, targetId: subId) }
            }
        }
        let compiled = DrawioCompilerEngine.compileSingleNoteStructureToXML(note: note, direction: direction, childNoteIdsByParagraphId: childNoteIds)
        let baseTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("笔记节点流图", "Note Flow") : note.title
        do {
            let saved = try saveCompiledDiagram(
                repository: repository, title: "\(baseTitle) — \(L10n.t("节点流图", "Node Flow"))", folderId: note.folderId, pageName: baseTitle,
                xml: compiled.xml, rawBindings: compiled.bindings.map { ($0.cellId, $0.label, $0.noteId) },
                edgeCount: compiled.edgeCount, icon: "flowchart", accentHex: "#2563EB", minNodeCount: 1
            )
            reloadDiagramsAndBindings(); appState.openDrawioStudio(diagramId: saved.diagram.id, spotlightNoteId: note.id)
            appState.showToast(L10n.t("已将笔记结构生成节点流图", "Compiled note structure into Node Flow"), icon: "wand.and.stars")
            return saved.diagram
        } catch {
            appState.showToast(L10n.t("生成失败：\(error.localizedDescription)", "Compile failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    @discardableResult
    public func compileFolderSubgraphToDiagram(folderId: UUID?, direction: DrawioFlowDirection = .leftToRight, isDark: Bool = false) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        canvasController.flushSnapshotNow()
        let resolvedFolder = folderId.flatMap { appState.foldersById[$0] }
        guard let candidates = try? readableNotesForCanvasAction(folderId: resolvedFolder?.id) else { return nil }
        let diagTitle = resolvedFolder.map { "\($0.name) — \(L10n.t("节点流图", "Node Flow"))" } ?? L10n.t("知识库节点流图", "Workspace Node Flow")
        guard !candidates.isEmpty else {
            appState.showToast(L10n.t("没有可编译的未锁定笔记", "No unlocked notes found to compile"), icon: "exclamationmark.circle", isError: true); return nil
        }
        let compiled = DrawioCompilerEngine.compileNotesSubgraphToXML(notes: candidates, links: appState.allLinks, diagramTitle: diagTitle, direction: direction)
        do {
            let saved = try saveCompiledDiagram(
                repository: repository, title: diagTitle, folderId: folderId, pageName: diagTitle,
                xml: compiled.xml, rawBindings: compiled.bindings.map { ($0.cellId, $0.label, $0.noteId) },
                edgeCount: compiled.edgeCount, icon: "point.3.connected.trianglepath.dotted", accentHex: "#7C3AED"
            )
            reloadDiagramsAndBindings(); appState.openDrawioStudio(diagramId: saved.diagram.id)
            appState.showToast(L10n.t("已将 \(saved.bindings.count) 篇笔记生成节点流图", "Compiled \(saved.bindings.count) notes into Node Flow"), icon: "sparkles")
            return saved.diagram
        } catch {
            appState.showToast(L10n.t("子图生成失败：\(error.localizedDescription)", "Subgraph compile failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    public func requestSynthesizeDiagramToNote(id: UUID? = nil) {
        appState?.flushPendingSaves(flushDrawioCanvas: false)
        let targetId = id ?? activeDiagram?.id
        if canvasController.isEngineReady && (targetId == nil || targetId == canvasController.activeDiagramId) {
            canvasController.flushSnapshotNow { [weak self] in _ = self?.synthesizeDiagramToNote(id: targetId) }
        } else { _ = synthesizeDiagramToNote(id: targetId) }
    }

    @discardableResult public func synthesizeActiveDiagramToNote() -> Note? { synthesizeDiagramToNote(id: nil) }

    @discardableResult
    public func synthesizeDiagramToNote(id: UUID? = nil) -> Note? {
        guard let appState else { return nil }
        appState.flushPendingSaves(flushDrawioCanvas: false)
        let resolved = id.flatMap { tid in diagrams.first(where: { $0.id == tid }) ?? (try? repository?.fetchDiagram(id: tid)) } ?? activeDiagram
        guard let diagram = resolved else { return nil }
        let bindings = allBindings.filter { $0.diagramId == diagram.id }
        let edges = DrawioCompilerEngine.extractDirectedEdges(fromXML: diagram.xmlContent)
        let unlockedIds = Set(appState.readableActiveNoteMetadata.map(\.id))
        let requiredIds = bindings.map(\.noteId) + edges.flatMap { [$0.sourceNoteId, $0.targetNoteId] }
        guard let notesById = try? existingNotesForCanvasEvents(ids: requiredIds) else { return nil }
        let doc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(diagram: diagram, bindings: bindings, directedEdges: edges, notesById: notesById, unlockedNoteIds: unlockedIds)
        guard let created = appState.createSynthesisNote(document: doc, inFolder: diagram.folderId ?? appState.resolvedCreationFolderId()) else { return nil }
        splitStudioNoteId = created.id; isSplitStudioVisible = true
        appState.showToast(L10n.t("已从节点流图汇总生成笔记", "Synthesized specification note from Node Flow"), icon: "doc.richtext")
        return created
    }

    private func finishImportedDiagramSelection(_ diagram: DrawioDiagram, autoBind: Bool, isDark: Bool) {
        reloadDiagramsAndBindings()
        selectDiagram(id: diagram.id, isDark: isDark, autoBindImportedVertices: autoBind)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.canvasController.flushSnapshotNow() }
        appState?.showToast(L10n.t("已导入「\(diagram.title)」", "Imported \"\(diagram.title)\""), icon: "square.and.arrow.down")
    }

    public func importDrawioFilesFromDisk(autoCreateNotesForImportedVertices: Bool = false, isDark: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = L10n.t("导入节点流图 (.drawio / .xml)", "Import Node Flow (.drawio / .xml)"); panel.prompt = L10n.t("导入", "Import")
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
        var allowed: [UTType] = [.xml, .plainText]
        if let drawioUT = UTType(filenameExtension: "drawio") { allowed.insert(drawioUT, at: 0) }
        panel.allowedContentTypes = allowed
        let cb = NSButton(checkboxWithTitle: L10n.t("自动为导入图形中的核心节点创建并绑定独立笔记 (1:1 融合)", "Auto-create & bind 1:1 notes for imported shapes"), target: nil, action: nil)
        cb.state = autoCreateNotesForImportedVertices ? .on : .off; cb.frame = NSRect(x: 0, y: 0, width: 380, height: 26)
        panel.accessoryView = cb; panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let shouldAutoBind = cb.state == .on
        var lastCreated: DrawioDiagram?
        for url in panel.urls {
            if let imported = importDrawioFile(at: url, autoBindVertices: shouldAutoBind, isDark: isDark, selectImmediately: false) { lastCreated = imported }
        }
        if let lastCreated { finishImportedDiagramSelection(lastCreated, autoBind: shouldAutoBind, isDark: isDark) }
    }

    @discardableResult
    public func importDrawioFile(at url: URL, autoBindVertices: Bool = false, isDark: Bool = false, selectImmediately: Bool = true) -> DrawioDiagram? {
        bootstrapIfNeeded()
        guard let repository, let rawXML = try? String(contentsOf: url, encoding: .utf8),
              !rawXML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let baseName = url.deletingPathExtension().lastPathComponent
        let created: DrawioDiagram
        do {
            created = try repository.createDiagram(
                title: baseName.isEmpty ? L10n.t("导入的节点流图", "Imported Node Flow") : baseName,
                folderId: appState?.resolvedCreationFolderId(), xmlContent: rawXML,
                svgPreview: DrawioCompilerEngine.generatePreviewSVG(fromXML: rawXML, isDark: isDark),
                icon: "square.and.arrow.down", accentHex: "#F08705",
                autoBindNewNodes: autoBindVertices, syncEdgesToNoteLinks: true, indexBindings: true
            )
        } catch {
            appState?.showToast(L10n.t("无法导入节点流图：\(error.localizedDescription)", "Could not import Node Flow: \(error.localizedDescription)"), icon: "exclamationmark.triangle", isError: true)
            return nil
        }
        previousDirectedEdgesByDiagram[created.id] = Self.notePairs(from: DrawioCompilerEngine.extractDirectedEdges(fromXML: rawXML))
        if selectImmediately { finishImportedDiagramSelection(created, autoBind: autoBindVertices, isDark: isDark) }
        return created
    }

    public func batchBindUnboundNodesOnActiveCanvas() {
        canvasController.autoBindAllUnboundVertices()
        appState?.showToast(L10n.t("已为未绑定形状创建并关联笔记", "Bound unbound shapes to notes"), icon: "link.badge.plus")
    }

    public func redactLockedNotesEverywhere(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        try? repository?.redactLockedNotesInAllDiagrams(noteIds: noteIds)
        canvasController.redactLockedNotesAcrossAllPages(noteIds)
        if isBootstrapped { reloadDiagramsAndBindings(); pushAllNoteMetadataOverlays() }
    }

    public func handleNotesPermanentlyDeleted(_ noteIds: [UUID]) {
        guard !noteIds.isEmpty else { return }
        for nid in noteIds {
            permanentlyDeletedNoteIds.insert(nid); autoSpawnedNoteIds.remove(nid)
            if splitStudioNoteId == nid { splitStudioNoteId = nil }
        }
        try? repository?.stripDeletedNotesFromAllDiagrams(noteIds: noteIds)
        canvasController.unbindNotesFromAllPages(noteIds)
        if isBootstrapped { reloadDiagramsAndBindings(); pushAllNoteMetadataOverlays() }
    }

    // MARK: - Canvas Insert, Drag-Drop, Spec Projection & Outline Expansion

    public func insertNoteOntoActiveCanvas(noteId: UUID, dropPoint: CGPoint? = nil) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted else { return }
        let isUnlocked = !note.isLocked || appState.isNoteUnlocked(note.id)
        let c = isUnlocked ? DrawioCompilerEngine.countChecklist(in: note.document) : (done: 0, total: 0)
        var meta: [String] = []
        if !isUnlocked { meta.append(L10n.t("🔒 已锁定", "🔒 Locked")) }
        else {
            if c.total > 0 { meta.append("✓ \(c.done)/\(c.total)") }
            if !note.tags.isEmpty { meta.append(note.tags.prefix(2).map { "#\($0)" }.joined(separator: " ")) }
        }
        let payload = DrawioCanvasInsertNotePayload(noteId: note.id, title: note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title,
                                                    subtitle: meta.joined(separator: " · "))
        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: [payload], edges: [], dropPoint: dropPoint)
        splitStudioNoteId = note.id
    }

    public func insertFolderSubgraphOntoActiveCanvas(folderId: UUID, dropPoint: CGPoint? = nil) {
        guard let appState, let folderNotes = try? readableNotesForCanvasAction(folderId: folderId) else { return }
        guard !folderNotes.isEmpty else {
            appState.showToast(L10n.t("文件夹内没有未锁定的笔记", "Folder has no unlocked notes"), icon: "folder", isError: true); return
        }
        let validIds = Set(folderNotes.map(\.id))
        let payloads = folderNotes.map { n -> DrawioCanvasInsertNotePayload in
            let c = DrawioCompilerEngine.countChecklist(in: n.document)
            let sub = c.total > 0 ? "✓ \(c.done)/\(c.total)" : (n.tags.first.map { "#\($0)" } ?? "")
            return DrawioCanvasInsertNotePayload(noteId: n.id, title: n.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : n.title, subtitle: sub)
        }
        let edges = appState.allLinks.filter { validIds.contains($0.sourceNoteId) && validIds.contains($0.targetNoteId) }
            .map { DrawioDirectedNoteEdge(sourceNoteId: $0.sourceNoteId, targetNoteId: $0.targetNoteId) }
        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: payloads, edges: edges, dropPoint: dropPoint)
        appState.showToast(L10n.t("已将文件夹中的 \(payloads.count) 篇笔记插入画布", "Inserted \(payloads.count) notes from folder onto canvas"), icon: "folder.badge.plus")
    }

    public func handleCanvasDropToken(_ rawToken: String, at location: CGPoint) -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["aexus-note:", "note:"] where trimmed.hasPrefix(prefix) {
            if let uuid = UUID(uuidString: String(trimmed.dropFirst(prefix.count))) { insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location); return true }
        }
        for prefix in ["aexus-folder:", "folder:"] where trimmed.hasPrefix(prefix) {
            if let uuid = UUID(uuidString: String(trimmed.dropFirst(prefix.count))) { insertFolderSubgraphOntoActiveCanvas(folderId: uuid, dropPoint: location); return true }
        }
        if let uuid = UUID(uuidString: trimmed), containsActiveNote(id: uuid) { insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location); return true }
        return false
    }

    public func projectNoteSpecToCanvasCell(noteId: UUID, cellId: String? = nil) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else { return }
        let title = note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title
        var firstLatex: String?
        outer: for seg in note.document.segments {
            if case .latex(_, let expr) = seg, !expr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { firstLatex = expr; break }
            if case .richText(_, let paras) = seg {
                for p in paras { for r in p.runs { if let l = r.latexExpression, !l.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { firstLatex = l; break outer } } }
            }
        }
        let c = DrawioCompilerEngine.countChecklist(in: note.document)
        var parts: [String] = []
        if c.total > 0 { parts.append("Tasks \(c.done)/\(c.total)") }
        let snip = note.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !snip.isEmpty { parts.append(String(snip.prefix(64))) }
        canvasController.projectNoteSpecOntoCell(cellId: cellId, noteId: noteId, title: title, specSubtitle: parts.joined(separator: " · "), latexFormula: firstLatex)
        appState.showToast(firstLatex != nil ? L10n.t("已将笔记标题与 LaTeX 公式投射到形状", "Projected Note title & LaTeX formula onto shape")
                           : L10n.t("已将笔记摘要投射到形状", "Projected Note summary onto shape"), icon: "sparkles.rectangle.stack")
    }

    public func expandNoteOutlineDownstreamOnCanvas(noteId: UUID, cellId: String) {
        guard let appState, let note = try? appState.hydrateNoteForAction(id: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else { return }
        var items: [String] = [], skippedTitle = false
        for case .richText(_, let paras) in note.document.segments {
            for p in paras {
                let txt = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !txt.isEmpty else { continue }
                if !skippedTitle && (p.style == .title || txt.caseInsensitiveCompare(note.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame) {
                    skippedTitle = true; continue
                }
                if [.heading, .subheading, .checklist, .bulletList, .numberedList].contains(p.style) { items.append(String(txt.prefix(54))) }
            }
        }
        guard !items.isEmpty else {
            appState.showToast(L10n.t("请先在笔记中添加标题或列表项后再展开子节点", "Add headings or list items in the note first to expand downstream"), icon: "list.bullet.indent", isError: true)
            return
        }
        var childSpecs: [(title: String, noteId: UUID?)] = []
        for title in items.prefix(10) {
            let subId = appState.createNoteWithExplicitId(id: UUID(), title: title, bodyText: "", inFolder: note.folderId)
            if let subId { autoSpawnedNoteIds.insert(subId); appState.connectNotesSilently(sourceId: note.id, targetId: subId) }
            childSpecs.append((title: title, noteId: subId))
        }
        appState.reloadAll(); pushAllNoteMetadataOverlays()
        canvasController.expandDownstreamChildren(parentCellId: cellId, children: childSpecs)
        appState.showToast(L10n.t("已将 \(childSpecs.count) 个大纲项展开为下游关联节点", "Expanded \(childSpecs.count) outline items as linked downstream nodes"), icon: "arrow.triangle.branch")
    }

    // MARK: - Live Overlay Metadata Push & Native -> Canvas Title Sync

    public func pushAllNoteMetadataOverlays() { prepareNoteOverlays(allowCancellationRetry: true) }
    func hasPendingCanvasLoad(for diagramID: UUID) -> Bool { pendingCanvasLoad?.diagramID == diagramID }

    private func performAfterNoteOverlaysReady(for diagramID: UUID, _ action: @escaping @MainActor () -> Void) {
        pendingCanvasLoad = PendingCanvasLoad(diagramID: diagramID, action: action); pushAllNoteMetadataOverlays()
    }

    private func releaseNoteOverlayProjection() {
        noteOverlayPreparationToken = UUID(); noteOverlayPreparationTask?.cancel(); noteOverlayPreparationTask = nil
        noteOverlayRefreshRequested = false; noteOverlayProjection.release()
    }

    private func publishNoteOverlays(_ metadata: [DrawioNoteOverlayMetadata]) {
        canvasController.syncNoteMetadataOverlays(metadata + detachedNoteOverlayMetadata())
        let load = pendingCanvasLoad; pendingCanvasLoad = nil; load?.action()
    }

    private func prepareNoteOverlays(allowCancellationRetry: Bool) {
        guard isCanvasFeatureActive, let appState, appState.noteCatalogStore.hasLoaded else { return }
        if let metadata = noteOverlayProjection.cachedMetadata(using: appState) {
            noteOverlayPreparationToken = UUID(); noteOverlayPreparationTask?.cancel(); noteOverlayPreparationTask = nil
            noteOverlayRefreshRequested = false; publishNoteOverlays(metadata); return
        }
        guard noteOverlayPreparationTask == nil else { noteOverlayRefreshRequested = true; return }
        let token = UUID(); noteOverlayPreparationToken = token
        noteOverlayPreparationTask = Task { [weak self, weak appState] in
            guard let self, let appState else { return }
            do {
                let metadata = try await self.noteOverlayProjection.prepare(using: appState)
                guard self.isCanvasFeatureActive, self.noteOverlayPreparationToken == token else { return }
                self.noteOverlayPreparationTask = nil
                let needsRefresh = self.noteOverlayRefreshRequested; self.noteOverlayRefreshRequested = false
                self.objectWillChange.send(); self.publishNoteOverlays(metadata)
                if needsRefresh { self.prepareNoteOverlays(allowCancellationRetry: true) }
            } catch {
                guard self.noteOverlayPreparationToken == token else { return }
                self.noteOverlayPreparationTask = nil
                let requestedRefresh = self.noteOverlayRefreshRequested; self.noteOverlayRefreshRequested = false
                if requestedRefresh || (allowCancellationRetry && error is CancellationError) { self.prepareNoteOverlays(allowCancellationRetry: false) }
            }
        }
    }

    public func notifyNativeNoteTitleOrMetricsChanged(noteId: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { canvasController.updateNoteTitleFromNative(noteId: noteId, newTitle: trimmed) }
        pushAllNoteMetadataOverlays()
    }

    // MARK: - Wire Canvas -> Native Bridge Events

    private func wireCanvasControllerCallbacks() {
        canvasController.makeSnapshotFailureReporter = { [weak self] diagramId, lifetime in
            let epoch = self?.snapshotPersistenceEpoch
            return { [weak self] in
                guard let self, let epoch, self.snapshotPersistenceEpoch == epoch, !self.confirmedDeletedDiagramIds.contains(diagramId) else { return }
                if self.unconfirmedSnapshotLifetimes[diagramId] == nil { self.unconfirmedSnapshotLifetimes[diagramId] = lifetime }
            }
        }
        canvasController.onCanvasActivityChanged = { [weak self] active in
            guard let self else { return }
            self.isCanvasFeatureActive = active
            if active { self.pushAllNoteMetadataOverlays() } else { self.releaseNoteOverlayProjection() }
        }
        canvasController.$selectedNoteId.removeDuplicates().sink { [weak self] nextNoteId in
            guard let self, self.followCanvasSelection, let nextNoteId, self.containsActiveNote(id: nextNoteId) else { return }
            if self.splitStudioNoteId != nextNoteId { self.splitStudioNoteId = nextNoteId }
        }.store(in: &cancellables)

        canvasController.onNodesCreated = { [weak self] events in
            guard let self, let appState = self.appState else { return }
            let requiredIds = events.map(\.noteId) + events.compactMap(\.clonedFromNoteId)
            guard let known = try? self.existingNotesForCanvasEvents(ids: requiredIds) else { return }
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
            var lastId: UUID?
            for ev in events {
                if let existing = known[ev.noteId] { if !existing.isDeleted { lastId = ev.noteId }; continue }
                let title = ev.plainTitle.isEmpty ? L10n.t("新节点", "New Node") : ev.plainTitle
                let body = ev.clonedFromNoteId.flatMap { known[$0] }.flatMap { (!$0.isDeleted && !$0.isLocked) ? $0.snippet : nil } ?? ""
                if let savedId = appState.createNoteWithExplicitId(id: ev.noteId, title: title, bodyText: body, inFolder: targetFolderId) {
                    self.autoSpawnedNoteIds.insert(savedId); lastId = savedId
                }
            }
            appState.reloadAll(); self.pushAllNoteMetadataOverlays()
            if let lastId, self.followCanvasSelection || self.splitStudioNoteId == nil { self.splitStudioNoteId = lastId }
        }

        canvasController.onNodesRestored = { [weak self] events in
            guard let self, let appState = self.appState else { return }
            let requiredIds = events.map(\.noteId).filter { !self.permanentlyDeletedNoteIds.contains($0) }
            let known: [UUID: Note]
            do { known = try self.existingNotesForCanvasEvents(ids: requiredIds) }
            catch {
                let purged = events.map(\.noteId).filter { self.permanentlyDeletedNoteIds.contains($0) }
                if !purged.isEmpty { self.canvasController.unbindNotesFromAllPages(purged) }; return
            }
            var didMutate = false, purgedToUnbind: [UUID] = [], lockedRestored: [UUID] = []
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
            for ev in events {
                if self.permanentlyDeletedNoteIds.contains(ev.noteId) { purgedToUnbind.append(ev.noteId); continue }
                if let existing = known[ev.noteId] {
                    if existing.isDeleted { appState.restoreNoteSilently(noteId: ev.noteId); didMutate = true }
                    let latest = appState.cachedNoteBody(for: ev.noteId) ?? appState.effectiveNoteBodyForFeature(existing)
                    if appState.isNoteRedactedLocked(latest) { lockedRestored.append(ev.noteId) }
                } else if appState.createNoteWithExplicitId(id: ev.noteId, title: ev.plainTitle.isEmpty ? L10n.t("已恢复节点", "Restored Node") : ev.plainTitle,
                                                            bodyText: "", inFolder: targetFolderId) != nil { didMutate = true }
            }
            if !purgedToUnbind.isEmpty { self.canvasController.unbindNotesFromAllPages(purgedToUnbind) }
            if !lockedRestored.isEmpty { self.redactLockedNotesEverywhere(lockedRestored) }
            if didMutate { appState.reloadAll(); self.pushAllNoteMetadataOverlays() }
        }

        canvasController.onNodesRenamed = { [weak self] events in
            guard let self, let appState = self.appState, let known = try? self.existingNotesForCanvasEvents(ids: events.map(\.noteId)) else { return }
            for ev in events {
                let title = ev.plainTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                if self.isDetachedPadNote(ev.noteId) { self.renameDetachedPadNote(id: ev.noteId, newTitle: title) }
                else if let stored = appState.cachedNoteBody(for: ev.noteId) ?? known[ev.noteId] {
                    let existing = appState.effectiveNoteBodyForFeature(stored)
                    if !existing.isDeleted, appState.isNoteUnlocked(ev.noteId), existing.title != title {
                        appState.renameNoteForDiagram(noteId: ev.noteId, newTitle: title)
                    }
                }
            }
            self.pushAllNoteMetadataOverlays()
        }

        canvasController.onNodesRemovedFromDiagram = { [weak self] _, unreferencedIds in
            guard let self, let appState = self.appState else { return }
            let candidates = unreferencedIds.filter { self.autoSpawnedNoteIds.contains($0) }
            guard let known = try? self.existingNotesForCanvasEvents(ids: candidates) else { return }
            var trashedAny = false
            for nid in unreferencedIds {
                guard self.autoSpawnedNoteIds.contains(nid), let c = known[nid], !c.isDeleted, !c.isLocked,
                      c.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !c.hasChecklist && !c.hasTables && !c.hasSketches && !c.hasAttachments && !c.hasMath else { continue }
                appState.softDeleteNoteSilently(noteId: nid); trashedAny = true
            }
            if trashedAny { appState.reloadAll(); self.pushAllNoteMetadataOverlays() }
        }

        canvasController.onDiagramSnapshot = { [weak self] in try? self?.persistCanvasSnapshot($0) }
        canvasController.onOpenNoteInSplitStudio = { [weak self] noteId, _ in
            guard let self, self.containsActiveNote(id: noteId) else { return }
            self.splitStudioNoteId = noteId; withAnimation(AexusMotion.panelSpring) { self.isSplitStudioVisible = true }
        }
        canvasController.onOpenBoundNote = { [weak self] in self?.openFloatingNoteWindow(noteId: $0.noteId, cellId: $0.cellId, shapeLabel: $0.shapeLabel) }
        canvasController.onJumpToFullNoteEditor = { [weak self] in self?.jumpToBoundNoteFromActiveCanvas(noteId: $0) }
        canvasController.onRequestProjectNoteSpec = { [weak self] in self?.projectNoteSpecToCanvasCell(noteId: $0, cellId: $1) }
        canvasController.onExpandNoteOutlineDownstream = { [weak self] in self?.expandNoteOutlineDownstreamOnCanvas(noteId: $0, cellId: $1) }
        canvasController.onRequestPickExistingNoteForCell = { [weak self] cellId, title in
            guard let self else { return }
            self.pendingCellIdForBinding = cellId; self.pendingCellTitleForBinding = title; self.isNotePickerPresented = true
        }
        canvasController.onSaveExportedFile = { [weak self] in self?.saveExportedDiagramPayload($0) }
        canvasController.onManualSaveFeedback = { [weak self] in
            self?.appState?.showToast(L10n.t("已保存节点流图与关联笔记", "Saved Node Flow & bound notes"), icon: "checkmark.circle.fill")
        }
    }

    private func saveExportedDiagramPayload(_ event: DrawioExportFileEvent) {
        let ext = event.format.lowercased()
        let baseTitle = activeDiagram?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? L10n.t("节点流图", "NodeFlow")
        let safeDefaultName = (event.filename.isEmpty || event.filename.hasPrefix("diagram.")) ? "\(baseTitle).\(ext)" : event.filename
        let contentType: UTType = switch ext {
        case "svg": .svg; case "png": .png; case "jpg", "jpeg": .jpeg; case "pdf": .pdf
        case "html", "htm": .html; default: UTType(filenameExtension: "drawio") ?? .xml
        }
        guard let saveURL = WindowManager.shared.chooseSaveLocation(
            title: L10n.t("导出节点流图", "Export Node Flow"), defaultFilename: safeDefaultName, allowedContentTypes: [contentType]
        ) else { return }
        do {
            if event.isBase64 {
                guard let decoded = Data(base64Encoded: event.rawDataString, options: .ignoreUnknownCharacters) else { throw CocoaError(.fileWriteUnknown) }
                try decoded.write(to: saveURL, options: .atomic)
            } else { try event.rawDataString.write(to: saveURL, atomically: true, encoding: .utf8) }
            appState?.showToast(L10n.t("已导出 \(saveURL.lastPathComponent)", "Exported \(saveURL.lastPathComponent)"), icon: "square.and.arrow.up")
        } catch {
            appState?.showToast(L10n.t("导出失败：\(error.localizedDescription)", "Export failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
