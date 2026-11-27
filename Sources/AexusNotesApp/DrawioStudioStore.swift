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
    @Published public var activeDiagramId: UUID? = nil
    @Published public private(set) var activeDiagramBindings: [DrawioNodeBinding] = []
    @Published public private(set) var allBindings: [DrawioNodeBinding] = []

    // Split Note Studio ("左图右文" Organic Live Editor)
    @Published public var isSplitStudioVisible: Bool = true
    @Published public var followCanvasSelection: Bool = true
    @Published public var splitStudioNoteId: UUID? = nil
    public weak var splitStudioHostView: NSView? = nil

    /// Returns the non-deleted `Note` for `id`, filtering out soft-deleted Recently Deleted notes.
    public func activeNote(for id: UUID) -> Note? {
        guard let note = appState?.note(for: id), !note.isDeleted else { return nil }
        return note
    }

    /// Bindings on the active diagram whose target `Note` still exists and is NOT in Recently Deleted.
    public var liveActiveDiagramBindings: [DrawioNodeBinding] {
        activeDiagramBindings.filter { binding in
            guard let appState else { return true }
            guard let note = appState.note(for: binding.noteId) else { return false }
            return !note.isDeleted
        }
    }

    /// Unified non-deleted note resolution for Split Note Studio, Fusion Toolbar, and Menu Commands.
    public var resolvedEffectiveSplitNoteId: UUID? {
        func valid(_ id: UUID?) -> UUID? {
            guard let id, activeNote(for: id) != nil else { return nil }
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
    @Published public var pendingCellIdForBinding: String? = nil
    @Published public var pendingCellTitleForBinding: String = ""

    @Published public private(set) var hasMountedWorkspace: Bool = false
    public private(set) var isBootstrapped: Bool = false

    private var autoSpawnedNoteIds: Set<UUID> = []
    private var permanentlyDeletedNoteIds: Set<UUID> = []
    private var previousDirectedEdgesByDiagram: [UUID: Set<DrawioNotePair>] = [:]
    private var cancellables: Set<AnyCancellable> = []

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

    // MARK: - Bootstrap & Reload

    public func bootstrapIfNeeded() {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        if let appState {
            let lockedIds = (appState.notes + appState.recentlyDeletedNotes)
                .filter { $0.isLocked && !appState.isNoteUnlocked($0.id) }
                .map(\.id)
            if !lockedIds.isEmpty {
                try? repository?.redactLockedNotesInAllDiagrams(noteIds: lockedIds)
            }
        }
        reloadDiagramsAndBindings()

        if diagrams.isEmpty, let repository {
            if let seeded = try? repository.createDiagram(
                title: "Architecture Blueprint",
                icon: "flowchart",
                accentHex: "#F08705",
                autoBindNewNodes: true,
                syncEdgesToNoteLinks: true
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
        autoSpawnedNoteIds.removeAll()
        permanentlyDeletedNoteIds.removeAll()
        previousDirectedEdgesByDiagram.removeAll()
        if let appState {
            let lockedIds = (appState.notes + appState.recentlyDeletedNotes)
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
        if let fetchedDiagrams = try? repository.fetchAllDiagrams() {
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
            // Push metadata overlays BEFORE `loadDiagram` so `noteMetadataMap` is already up to date when overlays render!
            pushAllNoteMetadataOverlays()

            if !forceReload
                && !autoBindImportedVertices
                && canvasController.isEngineReady
                && canvasController.activeDiagramId == id {
                canvasController.pushPreferences(autoBindNewNodes: target.autoBindNewNodes, darkMode: isDark)
                if let spotlight, spotlight.diagramId == id {
                    canvasController.spotlight(pageId: spotlight.pageId, cellId: spotlight.cellId, noteId: spotlight.noteId)
                }
            } else {
                canvasController.loadDiagram(
                    target,
                    darkMode: isDark,
                    spotlight: spotlight,
                    autoBindImportedVertices: autoBindImportedVertices
                )
            }

            if let spotlightNoteId = spotlight?.noteId, activeNote(for: spotlightNoteId) != nil {
                splitStudioNoteId = spotlightNoteId
                isSplitStudioVisible = true
            } else if splitStudioNoteId == nil || splitStudioNoteId.flatMap({ activeNote(for: $0) }) == nil {
                let fallbackSelected = appState?.selectedNoteId.flatMap { activeNote(for: $0)?.id }
                splitStudioNoteId = liveActiveDiagramBindings.first?.noteId ?? fallbackSelected
            }
        }
    }

    @discardableResult
    public func createBlankDiagram(
        title: String = "New Diagram",
        folderId: UUID? = nil,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository else { return nil }
        canvasController.flushSnapshotNow()
        do {
            let created = try repository.createDiagram(
                title: title,
                folderId: folderId,
                icon: "square.on.circle",
                accentHex: "#F08705",
                autoBindNewNodes: true,
                syncEdgesToNoteLinks: true
            )
            reloadDiagramsAndBindings()
            selectDiagram(id: created.id, isDark: isDark)
            appState?.showToast("Created diagram \"\(created.title)\"", icon: "square.on.circle")
            return created
        } catch {
            appState?.showToast("Could not create diagram: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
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
            return createBlankDiagram(title: "Untitled Diagram", isDark: isDark)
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
                autoBindNewNodes: true,
                syncEdgesToNoteLinks: true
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
            created.nodeCount = bindings.count
            created.edgeCount = compiled.edgeCount
            try repository.saveDiagramSnapshotAndBindings(
                diagramId: created.id,
                xmlContent: compiled.xml,
                svgPreview: previewSVG,
                nodeCount: bindings.count,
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
                isSplitStudioVisible = true
            }
            appState.showToast("Created \"\(template.title)\" with \(createdNoteIds.count) linked module notes", icon: "sparkles")
            return created
        } catch {
            appState.showToast("Template creation failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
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
            appState?.showToast(target.isPinned ? "Pinned diagram" : "Unpinned diagram", icon: target.isPinned ? "pin.fill" : "pin.slash")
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
                target.autoBindNewNodes ? "1:1 Auto-Note on New Nodes: ON" : "1:1 Auto-Note on New Nodes: OFF",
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
                target.syncEdgesToNoteLinks ? "Edge → Note WikiLink Sync: ON" : "Edge → Note WikiLink Sync: OFF",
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
            appState?.showToast("Duplicated diagram", icon: "doc.on.doc")
        }
    }

    public func deleteDiagram(id: UUID, isDark: Bool) {
        guard let repository else { return }
        do {
            try repository.deleteDiagram(id: id)
            previousDirectedEdgesByDiagram.removeValue(forKey: id)
            reloadDiagramsAndBindings()
            if diagrams.isEmpty {
                _ = createBlankDiagram(title: "Untitled Diagram", isDark: isDark)
            } else if let nextId = activeDiagram?.id {
                selectDiagram(id: nextId, isDark: isDark)
            }
            appState?.refreshActiveNoteContext()
            appState?.showToast("Deleted diagram (linked notes preserved)", icon: "trash")
        } catch {
            appState?.showToast("Delete failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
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
            appState.showToast("Cannot compile a deleted note in Recently Deleted", icon: "trash", isError: true)
            return nil
        }
        guard !note.isLocked || appState.isNoteUnlocked(note.id) else {
            appState.showToast("Unlock note before compiling to diagram", icon: "lock.fill", isError: true)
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
        let baseTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Note Diagram" : note.title
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: compiled.xml)
        do {
            let created = try repository.createDiagram(
                title: "\(baseTitle) — Diagram",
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
                nodeCount: max(1, bindings.count),
                edgeCount: compiled.edgeCount,
                pageCount: 1,
                bindings: bindings
            )
            previousDirectedEdgesByDiagram[created.id] = Self.notePairs(
                from: DrawioCompilerEngine.extractDirectedEdges(fromXML: compiled.xml)
            )
            reloadDiagramsAndBindings()
            appState.openDrawioStudio(diagramId: created.id, spotlightNoteId: note.id)
            appState.showToast("Compiled note structure into Draw.io diagram", icon: "wand.and.stars")
            return created
        } catch {
            appState.showToast("Compile failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

    /// Compiles all readable active notes inside `folderId` (or all readable notes when `nil`) + their `NoteLink`s into a Draw.io diagram.
    @discardableResult
    public func compileFolderSubgraphToDiagram(
        folderId: UUID?,
        direction: DrawioFlowDirection = .leftToRight,
        isDark: Bool = false
    ) -> DrawioDiagram? {
        guard let repository, let appState else { return nil }
        canvasController.flushSnapshotNow()

        let candidateNotes: [Note]
        let diagTitle: String
        if let folderId, let folder = appState.foldersById[folderId] {
            candidateNotes = appState.readableActiveNotes.filter { $0.folderId == folderId }
            diagTitle = "\(folder.name) — Architecture"
        } else {
            candidateNotes = appState.readableActiveNotes
            diagTitle = "Workspace Knowledge Architecture"
        }

        guard !candidateNotes.isEmpty else {
            appState.showToast("No unlocked notes found to compile", icon: "exclamationmark.circle", isError: true)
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
                nodeCount: bindings.count,
                edgeCount: compiled.edgeCount,
                pageCount: 1,
                bindings: bindings
            )
            previousDirectedEdgesByDiagram[created.id] = Self.notePairs(
                from: DrawioCompilerEngine.extractDirectedEdges(fromXML: compiled.xml)
            )
            reloadDiagramsAndBindings()
            appState.openDrawioStudio(diagramId: created.id)
            appState.showToast("Compiled \(bindings.count) notes into Draw.io diagram", icon: "sparkles")
            return created
        } catch {
            appState.showToast("Subgraph compile failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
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
        let unlockedIds = Set(appState.readableActiveNotes.map(\.id))
        let doc = DrawioCompilerEngine.compileDiagramToSynthesisDocument(
            diagram: diagram,
            bindings: bindings,
            directedEdges: edges,
            notesById: appState.liveNotesById,
            unlockedNoteIds: unlockedIds
        )

        let targetFolder = diagram.folderId ?? appState.resolvedCreationFolderId()
        guard let createdNote = appState.createSynthesisNote(document: doc, inFolder: targetFolder) else {
            return nil
        }
        splitStudioNoteId = createdNote.id
        isSplitStudioVisible = true
        appState.showToast("Synthesized architecture specification note", icon: "doc.richtext")
        return createdNote
    }

    /// Imports one or more local `.drawio` / `.xml` files from disk into Aexus Notes Draw.io Studio,
    /// with an interactive option to auto-bind all imported primary vertices 1:1 to real Notes!
    public func importDrawioFilesFromDisk(autoCreateNotesForImportedVertices: Bool = true, isDark: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = "Import Draw.io Diagrams (.drawio / .xml)"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var allowed: [UTType] = [.xml, .plainText]
        if let drawioUT = UTType(filenameExtension: "drawio") {
            allowed.insert(drawioUT, at: 0)
        }
        panel.allowedContentTypes = allowed

        let autoBindCheckbox = NSButton(
            checkboxWithTitle: "自动为导入图形中的核心节点创建并绑定独立笔记 (1:1 融合)",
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
            appState?.showToast("Imported \"\(lastCreated.title)\"", icon: "square.and.arrow.down")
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
        let previewSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: rawXML)
        guard let created = try? repository.createDiagram(
            title: baseName.isEmpty ? "Imported Diagram" : baseName,
            folderId: appState?.resolvedCreationFolderId(),
            xmlContent: rawXML,
            svgPreview: previewSVG,
            icon: "square.and.arrow.down",
            accentHex: "#F08705",
            autoBindNewNodes: true,
            syncEdgesToNoteLinks: true
        ) else {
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
            appState?.showToast("Imported \"\(created.title)\"", icon: "square.and.arrow.down")
        }
        return created
    }

    public func batchBindUnboundNodesOnActiveCanvas() {
        canvasController.autoBindAllUnboundVertices()
        appState?.showToast("Bound unbound diagram nodes to notes", icon: "link.badge.plus")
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
        guard let appState, let note = appState.note(for: noteId), !note.isDeleted else { return }
        let isUnlocked = !note.isLocked || appState.isNoteUnlocked(note.id)
        let c = isUnlocked ? DrawioCompilerEngine.countChecklist(in: note.document) : (done: 0, total: 0)
        var metaParts: [String] = []
        if !isUnlocked {
            metaParts.append("🔒 Locked")
        } else {
            if c.total > 0 { metaParts.append("✓ \(c.done)/\(c.total)") }
            if !note.tags.isEmpty { metaParts.append(note.tags.prefix(2).map { "#\($0)" }.joined(separator: " ")) }
        }
        let payload = DrawioCanvasInsertNotePayload(
            noteId: note.id,
            title: note.title.isEmpty ? "Untitled Note" : note.title,
            subtitle: metaParts.joined(separator: " · ")
        )
        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: [payload], edges: [], dropPoint: dropPoint)
        splitStudioNoteId = note.id
    }

    public func insertFolderSubgraphOntoActiveCanvas(folderId: UUID, dropPoint: CGPoint? = nil) {
        guard let appState else { return }
        let folderNotes = appState.readableActiveNotes.filter { $0.folderId == folderId }
        guard !folderNotes.isEmpty else {
            appState.showToast("Folder has no unlocked notes", icon: "folder", isError: true)
            return
        }
        let validIds = Set(folderNotes.map(\.id))
        let payloads: [DrawioCanvasInsertNotePayload] = folderNotes.map { n in
            let c = DrawioCompilerEngine.countChecklist(in: n.document)
            let sub = c.total > 0 ? "✓ \(c.done)/\(c.total)" : (n.tags.first.map { "#\($0)" } ?? "")
            return DrawioCanvasInsertNotePayload(
                noteId: n.id,
                title: n.title.isEmpty ? "Untitled Note" : n.title,
                subtitle: sub
            )
        }
        let edges: [DrawioDirectedNoteEdge] = appState.allLinks
            .filter { validIds.contains($0.sourceNoteId) && validIds.contains($0.targetNoteId) }
            .map { DrawioDirectedNoteEdge(sourceNoteId: $0.sourceNoteId, targetNoteId: $0.targetNoteId) }

        pushAllNoteMetadataOverlays()
        canvasController.insertNotesOnCanvas(notes: payloads, edges: edges, dropPoint: dropPoint)
        appState.showToast("Inserted \(payloads.count) notes from folder onto canvas", icon: "folder.badge.plus")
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
        } else if let uuid = UUID(uuidString: trimmed), activeNote(for: uuid) != nil {
            insertNoteOntoActiveCanvas(noteId: uuid, dropPoint: location)
            return true
        }
        return false
    }

    public func projectNoteSpecToCanvasCell(noteId: UUID, cellId: String? = nil) {
        guard let appState, let note = appState.note(for: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else {
            return
        }
        let title = note.title.isEmpty ? "Untitled Note" : note.title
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
            firstLatex != nil ? "Projected Note title & LaTeX formula onto shape" : "Projected Note summary onto shape",
            icon: "sparkles.rectangle.stack"
        )
    }

    public func expandNoteOutlineDownstreamOnCanvas(noteId: UUID, cellId: String) {
        guard let appState, let note = appState.note(for: noteId), !note.isDeleted, appState.isNoteUnlocked(noteId) else {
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
            appState.showToast("Add headings or list items in the note first to expand downstream", icon: "list.bullet.indent", isError: true)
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
        appState.showToast("Expanded \(childSpecs.count) outline items as linked downstream nodes", icon: "arrow.triangle.branch")
    }

    // MARK: - Live Overlay Metadata Push & Native -> Canvas Title Sync

    public func pushAllNoteMetadataOverlays() {
        guard let appState else { return }
        let foldersLookup = appState.foldersById
        let allRecords = appState.notes + appState.recentlyDeletedNotes
        let metadata: [DrawioNoteOverlayMetadata] = allRecords.map { note in
            let effective = appState.note(for: note.id) ?? note
            let folder = foldersLookup[effective.folderId]
            let folderHex = folder?.colorHex ?? "#F08705"
            let isRedacted = effective.isLocked && !appState.isNoteUnlocked(effective.id)
            let c = isRedacted ? (0, 0) : DrawioCompilerEngine.countChecklist(in: effective.document)
            return DrawioNoteOverlayMetadata(
                noteId: effective.id,
                title: effective.title.isEmpty ? "Untitled Note" : effective.title,
                snippet: isRedacted ? "Locked Note" : effective.snippet,
                folderName: folder?.name ?? "Notes",
                folderColorHex: folderHex,
                tags: isRedacted ? [] : effective.tags,
                wordCount: isRedacted ? 0 : effective.wordCount,
                checklistDone: c.0,
                checklistTotal: c.1,
                hasMath: isRedacted ? false : effective.hasMath,
                hasTables: isRedacted ? false : effective.hasTables,
                hasAttachments: isRedacted ? false : effective.hasAttachments,
                isPinned: effective.isPinned,
                isLocked: effective.isLocked,
                isRedacted: isRedacted,
                isDeleted: effective.isDeleted
            )
        }
        canvasController.syncNoteMetadataOverlays(metadata)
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
        canvasController.$selectedNoteId
            .removeDuplicates()
            .sink { [weak self] nextNoteId in
                guard let self, self.followCanvasSelection, let nextNoteId else { return }
                guard self.activeNote(for: nextNoteId) != nil else { return }
                if self.splitStudioNoteId != nextNoteId {
                    self.splitStudioNoteId = nextNoteId
                }
            }
            .store(in: &cancellables)

        canvasController.onNodesCreated = { [weak self] createdEvents in
            guard let self, let appState = self.appState else { return }
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()
            var lastCreatedNoteId: UUID?

            for ev in createdEvents {
                if let existing = appState.note(for: ev.noteId) {
                    if !existing.isDeleted {
                        lastCreatedNoteId = ev.noteId
                    }
                    continue
                }
                let initialTitle = ev.plainTitle.isEmpty ? "New Node" : ev.plainTitle
                var bodyText = ""
                if let sourceId = ev.clonedFromNoteId,
                   let sourceNote = appState.note(for: sourceId),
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
            var didMutate = false
            var purgedToUnbind: [UUID] = []
            var lockedRestoredIds: [UUID] = []
            let targetFolderId = self.activeDiagram?.folderId ?? appState.resolvedCreationFolderId()

            for ev in restoredEvents {
                if self.permanentlyDeletedNoteIds.contains(ev.noteId) {
                    purgedToUnbind.append(ev.noteId)
                    continue
                }
                if let existing = appState.note(for: ev.noteId) {
                    if existing.isDeleted {
                        appState.restoreNoteSilently(noteId: ev.noteId)
                        didMutate = true
                    }
                    let latest = appState.note(for: ev.noteId) ?? existing
                    if appState.isNoteRedactedLocked(latest) {
                        lockedRestoredIds.append(ev.noteId)
                    }
                } else {
                    let initialTitle = ev.plainTitle.isEmpty ? "Restored Node" : ev.plainTitle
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
            for ev in renamedEvents {
                let targetTitle = ev.plainTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !targetTitle.isEmpty else { continue }
                if let existing = appState.note(for: ev.noteId),
                   !existing.isDeleted,
                   appState.isNoteUnlocked(ev.noteId),
                   existing.title != targetTitle {
                    appState.renameNoteForDiagram(noteId: ev.noteId, newTitle: targetTitle)
                }
            }
            self.pushAllNoteMetadataOverlays()
        }

        canvasController.onNodesRemovedFromDiagram = { [weak self] _, unreferencedNoteIds in
            guard let self, let appState = self.appState else { return }
            // Only soft-delete empty auto-spawned stub notes so rich user notes are NEVER accidentally lost!
            var trashedAny = false
            for nid in unreferencedNoteIds {
                guard self.autoSpawnedNoteIds.contains(nid),
                      let candidate = appState.note(for: nid),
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
            guard let self, let repository = self.repository else { return }
            try? repository.saveDiagramSnapshotAndBindings(
                diagramId: snapshot.diagramId,
                xmlContent: snapshot.xmlContent,
                svgPreview: snapshot.svgPreview,
                nodeCount: snapshot.nodeCount,
                edgeCount: snapshot.edgeCount,
                pageCount: snapshot.pageCount,
                bindings: snapshot.bindings
            )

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
        }

        canvasController.onOpenNoteInSplitStudio = { [weak self] noteId, _ in
            guard let self, self.activeNote(for: noteId) != nil else { return }
            self.splitStudioNoteId = noteId
            self.isSplitStudioVisible = true
        }

        canvasController.onJumpToFullNoteEditor = { [weak self] noteId in
            guard let self, self.activeNote(for: noteId) != nil else { return }
            self.appState?.navigateToNote(id: noteId)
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
            self?.appState?.showToast("Saved Draw.io diagram & linked notes", icon: "checkmark.circle.fill")
        }
    }

    private func saveExportedDiagramPayload(_ event: DrawioExportFileEvent) {
        let ext = event.format.lowercased()
        let baseTitle = activeDiagram?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Diagram"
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
            title: "Export Draw.io Diagram",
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
            appState?.showToast("Exported \(saveURL.lastPathComponent)", icon: "square.and.arrow.up")
        } catch {
            appState?.showToast("Export failed: \(error.localizedDescription)", icon: "exclamationmark.triangle.fill", isError: true)
        }
    }
}
