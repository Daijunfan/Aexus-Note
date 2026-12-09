import Foundation
import SwiftUI
import Combine
import AexusCore
import AexusEditor

/// Creation-time note binding choice for a Topology Map node.
public enum TopologyNodeCreationBinding: Equatable {
    /// Pure node without any note bound.
    case unbound
    /// Bind to an existing Note in the Notes page.
    case existingNote(UUID)
    /// Simultaneously create a new Note in the Notes page and bind it.
    case newNotesPageNote
    /// Create a completely decoupled Map-owned Note (never appears in Notes page) and bind it.
    case newDecoupledMapNote
}

/// Main-actor observable store driving the minimalist VS Code-style Map workspace,
/// interactive topology canvas, 4-mode note binding, decoupled Map-owned Note editor,
/// and bidirectional Topology Code export/rendering.
@MainActor
public final class TopologyMapStore: ObservableObject {
    public let repository: TopologyMapRepository
    public weak var appState: AppState?

    @Published public private(set) var folders: [TopologyFolder] = []
    @Published public private(set) var maps: [TopologyMapDocument] = []
    @Published public var activeMapId: UUID? = nil
    @Published public var selectedNodeId: UUID? = nil {
        didSet {
            if selectedNodeId != nil && selectedEdgeId != nil {
                selectedEdgeId = nil
            }
        }
    }
    @Published public var selectedEdgeId: UUID? = nil {
        didSet {
            if selectedEdgeId != nil && selectedNodeId != nil {
                selectedNodeId = nil
            }
        }
    }
    @Published public var openNoteNodeId: UUID? = nil
    @Published public var isCodeDrawerPresented: Bool = false

    /// In-memory cache of decoupled Map-owned notes for instant 0ms `NoteEditorView` binding.
    @Published public private(set) var detachedNotesCache: [UUID: TopologyDetachedNote] = [:]

    public let detachedEditorCommandController = EditorCommandController()

    public enum CanvasZoomCommand { case zoomIn, zoomOut, reset }
    @Published public var pendingZoomCommand: (id: UUID, command: CanvasZoomCommand)? = nil

    private struct MapUndoSnapshot {
        let title: String
        let nodes: [TopologyNode]
        let edges: [TopologyEdge]
        let detachedNotes: [UUID: TopologyDetachedNote]
    }
    private func captureUndoSnapshot(for map: TopologyMapDocument) -> MapUndoSnapshot {
        var detached: [UUID: TopologyDetachedNote] = [:]
        for node in map.nodes {
            if case .detachedMapNote(let id) = node.noteBinding, let note = detachedNote(for: id) {
                detached[id] = note
            }
        }
        return MapUndoSnapshot(title: map.title, nodes: map.nodes, edges: map.edges, detachedNotes: detached)
    }
    private func restoreDetachedNotes(from snapshot: MapUndoSnapshot, previousMap: TopologyMapDocument, restoredMap: TopologyMapDocument) {
        let neededIds = Set(restoredMap.nodes.compactMap(\.noteBinding.detachedMapNoteId))
        for id in neededIds {
            if detachedNotesCache[id] == nil, (try? repository.fetchDetachedNote(id: id)) == nil,
               let saved = snapshot.detachedNotes[id] {
                let persisted = (try? repository.saveDetachedNote(saved)) ?? saved
                detachedNotesCache[id] = persisted
            }
        }
        let previousIds = Set(previousMap.nodes.compactMap(\.noteBinding.detachedMapNoteId))
        for removedId in previousIds.subtracting(neededIds) {
            purgeDetachedNoteIfUnreferenced(removedId, excludingMap: restoredMap)
        }
    }
    private var undoStacks: [UUID: [MapUndoSnapshot]] = [:]
    private var redoStacks: [UUID: [MapUndoSnapshot]] = [:]
    private let maxUndoDepth = 40

    public var canUndoActiveMap: Bool {
        guard let id = activeMapId else { return false }
        return !(undoStacks[id]?.isEmpty ?? true)
    }

    public var canRedoActiveMap: Bool {
        guard let id = activeMapId else { return false }
        return !(redoStacks[id]?.isEmpty ?? true)
    }

    public func triggerZoomCommand(_ command: CanvasZoomCommand) {
        pendingZoomCommand = (UUID(), command)
    }

    public func undoActiveMap() {
        guard var current = activeMap, var stack = undoStacks[current.id], let prev = stack.popLast() else { return }
        let before = current
        undoStacks[current.id] = stack
        redoStacks[current.id, default: []].append(captureUndoSnapshot(for: current))
        current.title = prev.title
        current.nodes = prev.nodes
        current.edges = prev.edges
        if let selId = selectedNodeId, !current.nodes.contains(where: { $0.id == selId }) { selectedNodeId = nil }
        if let selEdgeId = selectedEdgeId, !current.edges.contains(where: { $0.id == selEdgeId }) { selectedEdgeId = nil }
        if let openId = openNoteNodeId, !current.nodes.contains(where: { $0.id == openId }) { openNoteNodeId = nil }
        restoreDetachedNotes(from: prev, previousMap: before, restoredMap: current)
        persistActiveMap(current, recordUndo: false)
    }

    public func redoActiveMap() {
        guard var current = activeMap, var stack = redoStacks[current.id], let next = stack.popLast() else { return }
        let before = current
        redoStacks[current.id] = stack
        undoStacks[current.id, default: []].append(captureUndoSnapshot(for: current))
        current.title = next.title
        current.nodes = next.nodes
        current.edges = next.edges
        if let selId = selectedNodeId, !current.nodes.contains(where: { $0.id == selId }) { selectedNodeId = nil }
        if let selEdgeId = selectedEdgeId, !current.edges.contains(where: { $0.id == selEdgeId }) { selectedEdgeId = nil }
        if let openId = openNoteNodeId, !current.nodes.contains(where: { $0.id == openId }) { openNoteNodeId = nil }
        restoreDetachedNotes(from: next, previousMap: before, restoredMap: current)
        persistActiveMap(current, recordUndo: false)
    }

    private var hasBootstrapped = false
    private var pendingDetachedSaveTasks: [UUID: Task<Void, Never>] = [:]
    private var dirtyDetachedNoteIds: Set<UUID> = []

    public init(database: DatabaseManager) {
        self.repository = TopologyMapRepository(database: database)
    }

    public var activeMap: TopologyMapDocument? {
        guard let activeMapId else { return nil }
        return maps.first(where: { $0.id == activeMapId })
    }

    public var selectedNode: TopologyNode? {
        guard let selectedNodeId, let map = activeMap else { return nil }
        return map.nodes.first(where: { $0.id == selectedNodeId })
    }

    public var selectedEdge: TopologyEdge? {
        guard let selectedEdgeId, let map = activeMap else { return nil }
        return map.edges.first(where: { $0.id == selectedEdgeId })
    }

    public var openNoteNode: TopologyNode? {
        guard let openNoteNodeId, let map = activeMap else { return nil }
        return map.nodes.first(where: { $0.id == openNoteNodeId })
    }

    // MARK: - Bootstrap & Reload

    public func bootstrapIfNeeded() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        _ = try? repository.pruneOrphanedDetachedNotes()
        reloadAll()
        if maps.isEmpty {
            seedInitialMapIfEmpty()
        } else if activeMapId == nil {
            activeMapId = maps.first?.id
            preloadDetachedNotesForActiveMap()
        }
    }

    public func reloadAll() {
        do {
            folders = try repository.fetchAllFolders()
            maps = try repository.fetchAllMaps()
            if let currentId = activeMapId, !maps.contains(where: { $0.id == currentId }) {
                activeMapId = maps.first?.id
                selectedNodeId = nil
                selectedEdgeId = nil
                openNoteNodeId = nil
            } else if activeMapId == nil {
                activeMapId = maps.first?.id
            }
            preloadDetachedNotesForActiveMap()
        } catch {
            appState?.showToast(
                L10n.t("加载图谱失败：\(error.localizedDescription)", "Failed to load maps: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
        }
    }

    private func seedInitialMapIfEmpty() {
        let n1 = TopologyNode(
            code: "n1",
            title: L10n.t("核心想法", "Core Idea"),
            x: 180,
            y: 220,
            colorHex: "#007AFF",
            noteBinding: .none
        )
        let n2 = TopologyNode(
            code: "n2",
            title: L10n.t("关联概念", "Related Concept"),
            x: 470,
            y: 220,
            colorHex: "#34C759",
            noteBinding: .none
        )
        let edge = TopologyEdge(sourceNodeId: n1.id, targetNodeId: n2.id, label: "")
        if let created = createMap(
            title: L10n.t("我的第一个图谱", "My First Map"),
            folderId: nil,
            nodes: [n1, n2],
            edges: [edge]
        ) {
            activeMapId = created.id
        }
    }

    private func preloadDetachedNotesForActiveMap() {
        guard let mapId = activeMapId else { return }
        if let fetched = try? repository.fetchDetachedNotes(forMap: mapId) {
            for item in fetched where !dirtyDetachedNoteIds.contains(item.id) {
                detachedNotesCache[item.id] = item
            }
        }
    }

    // MARK: - Folder CRUD

    @discardableResult
    public func createFolder(name: String, parentId: UUID? = nil) -> TopologyFolder? {
        do {
            let folder = try repository.createFolder(name: name, parentId: parentId)
            folders = try repository.fetchAllFolders()
            return folder
        } catch {
            showError(error)
            return nil
        }
    }

    public func renameFolder(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try repository.renameFolder(id: id, name: trimmed)
            folders = try repository.fetchAllFolders()
        } catch {
            showError(error)
        }
    }

    public func moveFolder(id: UUID, toParent parentId: UUID?) {
        do {
            try repository.moveFolder(id: id, toParent: parentId)
            folders = try repository.fetchAllFolders()
        } catch {
            showError(error)
        }
    }

    public func deleteFolder(id: UUID) {
        do {
            try repository.deleteFolder(id: id)
            folders = try repository.fetchAllFolders()
            maps = try repository.fetchAllMaps()
        } catch {
            showError(error)
        }
    }

    // MARK: - Map CRUD

    @discardableResult
    public func createMap(
        title: String,
        folderId: UUID? = nil,
        nodes: [TopologyNode] = [],
        edges: [TopologyEdge] = []
    ) -> TopologyMapDocument? {
        flushPendingDetachedNoteSaves()
        do {
            let created = try repository.createMap(title: title, folderId: folderId, nodes: nodes, edges: edges)
            maps = try repository.fetchAllMaps()
            selectMap(id: created.id)
            return created
        } catch {
            showError(error)
            return nil
        }
    }

    public func selectMap(id: UUID) {
        if activeMapId == id { return }
        flushPendingDetachedNoteSaves()
        activeMapId = id
        selectedNodeId = nil
        selectedEdgeId = nil
        openNoteNodeId = nil
        preloadDetachedNotesForActiveMap()
    }

    public func renameMap(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try repository.renameMap(id: id, title: trimmed)
            if let idx = maps.firstIndex(where: { $0.id == id }) {
                maps[idx].title = trimmed
                maps[idx].updatedAt = Date()
            }
        } catch {
            showError(error)
        }
    }

    public func moveMap(id: UUID, toFolder folderId: UUID?) {
        do {
            try repository.moveMap(id: id, toFolder: folderId)
            maps = try repository.fetchAllMaps()
        } catch {
            showError(error)
        }
    }

    @discardableResult
    public func duplicateMap(id: UUID) -> TopologyMapDocument? {
        flushPendingDetachedNoteSaves()
        do {
            guard let copy = try repository.duplicateMap(id: id) else { return nil }
            maps = try repository.fetchAllMaps()
            selectMap(id: copy.id)
            return copy
        } catch {
            showError(error)
            return nil
        }
    }

    public func deleteMap(id: UUID, preferredNextId: UUID? = nil) {
        flushPendingDetachedNoteSaves()
        let fallbackNextId = SidebarDeletionSelection.nextItemAfterDeleting(orderedIds: maps.map(\.id), deleting: [id], anchorId: activeMapId == id ? id : nil)
        let ownedDetachedIds = detachedNotesCache.values.filter { $0.mapId == id }.map(\.id)
        do {
            try repository.deleteMap(id: id)
            undoStacks.removeValue(forKey: id)
            redoStacks.removeValue(forKey: id)
            for detachedId in ownedDetachedIds {
                pendingDetachedSaveTasks[detachedId]?.cancel()
                pendingDetachedSaveTasks.removeValue(forKey: detachedId)
                dirtyDetachedNoteIds.remove(detachedId)
                detachedNotesCache.removeValue(forKey: detachedId)
            }
            maps = try repository.fetchAllMaps()
            if activeMapId == id {
                activeMapId = [preferredNextId, fallbackNextId, maps.first?.id].compactMap { $0 }.first { cid in maps.contains(where: { $0.id == cid }) }
                selectedNodeId = nil
                selectedEdgeId = nil
                openNoteNodeId = nil
                preloadDetachedNotesForActiveMap()
            }
        } catch {
            showError(error)
        }
    }

    public func handleNotesChanged(trashedIds: [UUID] = [], permanentlyDeletedIds: [UUID] = []) {
        guard hasBootstrapped else { return }
        let removedSet = Set(trashedIds).union(permanentlyDeletedIds)
        guard !removedSet.isEmpty else { return }
        if let openId = openNoteNodeId,
           let openNode = activeMap?.nodes.first(where: { $0.id == openId }),
           case .linkedNote(let linkedId) = openNode.noteBinding,
           removedSet.contains(linkedId) {
            openNoteNodeId = nil
        }
        let permanentSet = Set(permanentlyDeletedIds)
        guard !permanentSet.isEmpty else { return }
        for idx in maps.indices {
            var updated = maps[idx]
            var changed = false
            for nIdx in updated.nodes.indices {
                if case .linkedNote(let linkedId) = updated.nodes[nIdx].noteBinding, permanentSet.contains(linkedId) {
                    updated.nodes[nIdx].noteBinding = .none
                    changed = true
                }
            }
            if changed {
                let saved = (try? repository.saveMap(updated)) ?? updated
                maps[idx] = saved
            }
        }
    }

    // MARK: - Node & Edge Operations

    @discardableResult
    public func addNode(
        title: String,
        at point: CGPoint,
        colorHex: String? = nil,
        binding: TopologyNodeCreationBinding = .unbound,
        connectFrom sourceNodeId: UUID? = nil,
        openNoteIfBound: Bool = false
    ) -> TopologyNode? {
        guard var map = activeMap else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("新节点", "New Node") : trimmed

        var resolvedBinding: TopologyNodeNoteBinding = .none
        switch binding {
        case .unbound:
            resolvedBinding = .none
        case .existingNote(let noteId):
            resolvedBinding = .linkedNote(noteId: noteId)
        case .newNotesPageNote:
            if let createdNoteId = appState?.createNoteForDiagram(title: resolvedTitle) {
                resolvedBinding = .linkedNote(noteId: createdNoteId)
            }
        case .newDecoupledMapNote:
            if let detached = try? repository.createDetachedNote(mapId: map.id, title: resolvedTitle) {
                detachedNotesCache[detached.id] = detached
                resolvedBinding = .detachedMapNote(mapNoteId: detached.id)
            }
        }

        let node = TopologyNode(
            id: UUID(),
            code: map.nextAvailableNodeCode(),
            title: resolvedTitle,
            x: Double(point.x),
            y: Double(point.y),
            colorHex: colorHex,
            noteBinding: resolvedBinding
        )
        map.nodes.append(node)
        if let sourceNodeId, map.nodes.contains(where: { $0.id == sourceNodeId }) {
            map.edges.append(TopologyEdge(sourceNodeId: sourceNodeId, targetNodeId: node.id, label: ""))
        }

        persistActiveMap(map)
        selectedNodeId = node.id
        selectedEdgeId = nil
        if openNoteIfBound && resolvedBinding.isBound {
            openNoteNodeId = node.id
        }
        return node
    }

    public func updateNodePosition(nodeId: UUID, x: Double, y: Double, commit: Bool) {
        guard let mapIdx = maps.firstIndex(where: { $0.id == activeMapId }),
              let nodeIdx = maps[mapIdx].nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        maps[mapIdx].nodes[nodeIdx].x = x
        maps[mapIdx].nodes[nodeIdx].y = y
        if commit {
            persistActiveMap(maps[mapIdx])
        }
    }

    public func updateNodeTitle(nodeId: UUID, title: String) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        map.nodes[idx].title = trimmed
        persistActiveMap(map)
    }

    public func updateNodeColor(nodeId: UUID, colorHex: String?) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        map.nodes[idx].colorHex = colorHex
        persistActiveMap(map)
    }

    public func deleteNode(nodeId: UUID) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let removed = map.nodes.remove(at: idx)
        map.edges.removeAll { $0.sourceNodeId == nodeId || $0.targetNodeId == nodeId }

        if let removedDetachedId = removed.noteBinding.detachedMapNoteId {
            flushDetachedNote(id: removedDetachedId)
        }
        if selectedNodeId == nodeId { selectedNodeId = nil }
        if openNoteNodeId == nodeId { openNoteNodeId = nil }
        persistActiveMap(map)
        if case .detachedMapNote(let detachedId) = removed.noteBinding {
            purgeDetachedNoteIfUnreferenced(detachedId, excludingMap: map)
        }
    }

    @discardableResult
    public func connectNodes(sourceId: UUID, targetId: UUID, label: String = "") -> TopologyEdge? {
        guard sourceId != targetId, var map = activeMap else { return nil }
        guard map.nodes.contains(where: { $0.id == sourceId }),
              map.nodes.contains(where: { $0.id == targetId }) else { return nil }

        // Avoid exact duplicate edge in the same direction
        if let existing = map.edges.first(where: { $0.sourceNodeId == sourceId && $0.targetNodeId == targetId }) {
            selectedEdgeId = existing.id
            selectedNodeId = nil
            return existing
        }

        let edge = TopologyEdge(sourceNodeId: sourceId, targetNodeId: targetId, label: label)
        map.edges.append(edge)
        persistActiveMap(map)
        selectedEdgeId = edge.id
        selectedNodeId = nil
        return edge
    }

    public func updateEdgeLabel(edgeId: UUID, label: String) {
        guard var map = activeMap,
              let idx = map.edges.firstIndex(where: { $0.id == edgeId }) else { return }
        map.edges[idx].label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        persistActiveMap(map)
    }

    public func reverseEdge(edgeId: UUID) {
        guard var map = activeMap,
              let idx = map.edges.firstIndex(where: { $0.id == edgeId }) else { return }
        let oldSrc = map.edges[idx].sourceNodeId
        map.edges[idx].sourceNodeId = map.edges[idx].targetNodeId
        map.edges[idx].targetNodeId = oldSrc
        persistActiveMap(map)
    }

    public func updateEdgeStyle(edgeId: UUID, style: TopologyEdgeStyle) {
        guard var map = activeMap,
              let idx = map.edges.firstIndex(where: { $0.id == edgeId }) else { return }
        map.edges[idx].style = style
        persistActiveMap(map)
    }

    public func updateEdgeArrowStyle(edgeId: UUID, arrowStyle: TopologyEdgeArrowStyle) {
        guard var map = activeMap,
              let idx = map.edges.firstIndex(where: { $0.id == edgeId }) else { return }
        map.edges[idx].arrowStyle = arrowStyle
        persistActiveMap(map)
    }

    public func updateEdgeColor(edgeId: UUID, colorHex: String?) {
        guard var map = activeMap,
              let idx = map.edges.firstIndex(where: { $0.id == edgeId }) else { return }
        map.edges[idx].colorHex = colorHex
        persistActiveMap(map)
    }

    public func deleteEdge(edgeId: UUID) {
        guard var map = activeMap else { return }
        map.edges.removeAll { $0.id == edgeId }
        if selectedEdgeId == edgeId { selectedEdgeId = nil }
        persistActiveMap(map)
    }

    public func autoLayoutActiveMap() {
        guard var map = activeMap, !map.nodes.isEmpty else { return }
        TopologyCodeCodec.applyAutoLayout(nodes: &map.nodes, edges: map.edges, onlyIndices: nil)
        persistActiveMap(map)
    }

    // MARK: - 4-Mode Note Binding on Existing Node

    private func purgeDetachedNoteIfUnreferenced(_ detachedId: UUID, excludingMap updatedMap: TopologyMapDocument? = nil) {
        let candidateMaps = maps.map { m -> TopologyMapDocument in
            if let updatedMap, m.id == updatedMap.id { return updatedMap }
            return m
        }
        let stillReferenced = candidateMaps.contains { map in
            map.nodes.contains { node in
                if case .detachedMapNote(let id) = node.noteBinding { return id == detachedId }
                return false
            }
        }
        guard !stillReferenced else { return }
        pendingDetachedSaveTasks[detachedId]?.cancel()
        pendingDetachedSaveTasks.removeValue(forKey: detachedId)
        dirtyDetachedNoteIds.remove(detachedId)
        detachedNotesCache.removeValue(forKey: detachedId)
        try? repository.deleteDetachedNote(id: detachedId)
    }

    public func unbindNote(fromNode nodeId: UUID, deleteDetachedIfOwned: Bool = true) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let oldBinding = map.nodes[idx].noteBinding
        map.nodes[idx].noteBinding = .none
        if openNoteNodeId == nodeId {
            openNoteNodeId = nil
        }
        persistActiveMap(map)
        if deleteDetachedIfOwned, case .detachedMapNote(let detachedId) = oldBinding {
            purgeDetachedNoteIfUnreferenced(detachedId, excludingMap: map)
            appState?.showToast(
                L10n.t("已解除绑定并自动删除孤儿 Map 笔记", "Unbound and deleted detached Map note"),
                icon: "trash"
            )
        }
    }

    public func bindExistingNote(noteId: UUID, toNode nodeId: UUID, openImmediately: Bool = true) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let previousDetachedId = map.nodes[idx].noteBinding.detachedMapNoteId
        map.nodes[idx].noteBinding = .linkedNote(noteId: noteId)
        persistActiveMap(map)
        if let previousDetachedId {
            purgeDetachedNoteIfUnreferenced(previousDetachedId, excludingMap: map)
        }
        if openImmediately {
            openNoteNodeId = nodeId
        }
    }

    public func createAndBindNotesPageNote(forNode nodeId: UUID, openImmediately: Bool = true) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let title = map.nodes[idx].title
        let previousDetachedId = map.nodes[idx].noteBinding.detachedMapNoteId
        guard let noteId = appState?.createNoteForDiagram(title: title) else { return }
        map.nodes[idx].noteBinding = .linkedNote(noteId: noteId)
        persistActiveMap(map)
        if let previousDetachedId {
            purgeDetachedNoteIfUnreferenced(previousDetachedId, excludingMap: map)
        }
        if openImmediately {
            openNoteNodeId = nodeId
        }
        appState?.showToast(
            L10n.t("已在 Notes 中新建并绑定「\(title)」", "Created & bound \"\(title)\" in Notes"),
            icon: "doc.badge.plus"
        )
    }

    public func createAndBindDecoupledMapNote(forNode nodeId: UUID, openImmediately: Bool = true) {
        guard var map = activeMap,
              let idx = map.nodes.firstIndex(where: { $0.id == nodeId }) else { return }
        let title = map.nodes[idx].title
        let previousDetachedId = map.nodes[idx].noteBinding.detachedMapNoteId
        do {
            let detached = try repository.createDetachedNote(mapId: map.id, title: title)
            detachedNotesCache[detached.id] = detached
            map.nodes[idx].noteBinding = .detachedMapNote(mapNoteId: detached.id)
            persistActiveMap(map)
            if let previousDetachedId, previousDetachedId != detached.id {
                purgeDetachedNoteIfUnreferenced(previousDetachedId, excludingMap: map)
            }
            if openImmediately {
                openNoteNodeId = nodeId
            }
            appState?.showToast(
                L10n.t("已创建独立 Map 笔记「\(title)」", "Created decoupled Map note \"\(title)\""),
                icon: "doc.plaintext"
            )
        } catch {
            showError(error)
        }
    }

    public func openBoundNote(forNode nodeId: UUID) {
        guard let map = activeMap,
              let node = map.nodes.first(where: { $0.id == nodeId }),
              node.noteBinding.isBound else { return }
        if case .detachedMapNote(let detachedId) = node.noteBinding,
           detachedNotesCache[detachedId] == nil,
           let loaded = try? repository.fetchDetachedNote(id: detachedId) {
            detachedNotesCache[detachedId] = loaded
        }
        openNoteNodeId = nodeId
    }

    public func closeNotePane() {
        flushPendingDetachedNoteSaves()
        openNoteNodeId = nil
    }

    // MARK: - Decoupled Map-Owned Note Document Binding

    public func detachedNote(for id: UUID) -> TopologyDetachedNote? {
        if let cached = detachedNotesCache[id] {
            return cached
        }
        if let loaded = try? repository.fetchDetachedNote(id: id) {
            Task { @MainActor [weak self] in
                self?.detachedNotesCache[id] = loaded
            }
            return loaded
        }
        return nil
    }

    public func detachedDocumentBinding(for mapNoteId: UUID) -> Binding<NoteDocument> {
        Binding(
            get: { [weak self] in
                self?.detachedNote(for: mapNoteId)?.document ?? NoteDocument.fromPlainText("")
            },
            set: { [weak self] newDoc in
                self?.updateDetachedNoteDocument(id: mapNoteId, document: newDoc)
            }
        )
    }

    public func updateDetachedNoteDocument(id: UUID, document: NoteDocument) {
        guard var note = detachedNote(for: id) else { return }
        note.document = document
        let extractedTitle = document.extractedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extractedTitle.isEmpty {
            note.title = extractedTitle
        }
        note.updatedAt = Date()
        detachedNotesCache[id] = note
        dirtyDetachedNoteIds.insert(id)

        pendingDetachedSaveTasks[id]?.cancel()
        pendingDetachedSaveTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.flushDetachedNote(id: id)
        }
    }

    public func flushPendingDetachedNoteSaves() {
        let ids = Array(dirtyDetachedNoteIds)
        for id in ids {
            pendingDetachedSaveTasks[id]?.cancel()
            pendingDetachedSaveTasks.removeValue(forKey: id)
            flushDetachedNote(id: id)
        }
    }

    private func flushDetachedNote(id: UUID) {
        guard dirtyDetachedNoteIds.contains(id), let note = detachedNotesCache[id] else { return }
        dirtyDetachedNoteIds.remove(id)
        pendingDetachedSaveTasks.removeValue(forKey: id)
        _ = try? repository.saveDetachedNote(note)
    }

    // MARK: - Bidirectional Topology Code Export & Rendering

    public func exportActiveMapCode() -> String {
        guard let map = activeMap else {
            return "map \"\(L10n.t("未命名图谱", "Untitled Map"))\""
        }
        return TopologyCodeCodec.exportCode(map: map) { [weak self] noteId in
            self?.appState?.persistedReferenceNoteSummary(for: noteId)?.title
        }
    }

    @discardableResult
    public func applyCodeToActiveMap(_ code: String) -> Result<Int, TopologyCodeError> {
        guard var map = activeMap else {
            switch createMapFromCode(code, folderId: nil) {
            case .success(let created):
                return .success(created.nodes.count)
            case .failure(let error):
                return .failure(error)
            }
        }

        let parsedResult = TopologyCodeCodec.parseCode(code, existingMap: map) { [weak self] noteTitle in
            self?.resolveNoteIdByTitle(noteTitle)
        }

        switch parsedResult {
        case .failure(let error):
            return .failure(error)
        case .success(let parsed):
            if let title = parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                map.title = title
            }
            var nodes = parsed.nodes
            for needingId in parsed.nodeIdsNeedingDetachedNote {
                if let idx = nodes.firstIndex(where: { $0.id == needingId }),
                   let detached = try? repository.createDetachedNote(mapId: map.id, title: nodes[idx].title) {
                    detachedNotesCache[detached.id] = detached
                    nodes[idx].noteBinding = .detachedMapNote(mapNoteId: detached.id)
                }
            }
            map.nodes = nodes
            map.edges = parsed.edges
            persistActiveMap(map)
            selectedNodeId = nil
            selectedEdgeId = nil
            if let openId = openNoteNodeId, !map.nodes.contains(where: { $0.id == openId }) {
                openNoteNodeId = nil
            }
            appState?.showToast(
                L10n.t("已根据代码渲染图谱（\(map.nodes.count) 节点 · \(map.edges.count) 连线）", "Rendered map from code (\(map.nodes.count) nodes · \(map.edges.count) edges)"),
                icon: "chevron.left.forwardslash.chevron.right"
            )
            return .success(map.nodes.count)
        }
    }

    @discardableResult
    public func createMapFromCode(_ code: String, folderId: UUID? = nil) -> Result<TopologyMapDocument, TopologyCodeError> {
        let parsedResult = TopologyCodeCodec.parseCode(code, existingMap: nil) { [weak self] noteTitle in
            self?.resolveNoteIdByTitle(noteTitle)
        }

        switch parsedResult {
        case .failure(let error):
            return .failure(error)
        case .success(let parsed):
            let title = parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = (title?.isEmpty == false) ? title! : L10n.t("代码生成的图谱", "Generated Map")
            guard var created = createMap(
                title: resolvedTitle,
                folderId: folderId,
                nodes: parsed.nodes,
                edges: parsed.edges
            ) else {
                return .failure(TopologyCodeError([TopologyCodeDiagnostic(line: 1, message: L10n.t("创建图谱失败", "Failed to create map"))]))
            }
            if !parsed.nodeIdsNeedingDetachedNote.isEmpty {
                for needingId in parsed.nodeIdsNeedingDetachedNote {
                    if let idx = created.nodes.firstIndex(where: { $0.id == needingId }),
                       let detached = try? repository.createDetachedNote(mapId: created.id, title: created.nodes[idx].title) {
                        detachedNotesCache[detached.id] = detached
                        created.nodes[idx].noteBinding = .detachedMapNote(mapNoteId: detached.id)
                    }
                }
                persistActiveMap(created)
            }
            appState?.showToast(
                L10n.t("已从代码新建图谱「\(created.title)」", "Created map \"\(created.title)\" from code"),
                icon: "sparkles"
            )
            return .success(created)
        }
    }

    // MARK: - Helpers

    private func resolveNoteIdByTitle(_ rawTitle: String) -> UUID? {
        let target = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty, let summaries = appState?.activeNoteSummaries else { return nil }
        return summaries.first(where: { !$0.isDeleted && $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target })?.id
    }

    private func persistActiveMap(_ map: TopologyMapDocument, recordUndo: Bool = true) {
        if recordUndo, let idx = maps.firstIndex(where: { $0.id == map.id }) {
            let prev = maps[idx]
            if prev.nodes != map.nodes || prev.edges != map.edges || prev.title != map.title {
                var stack = undoStacks[map.id] ?? []
                stack.append(captureUndoSnapshot(for: prev))
                if stack.count > maxUndoDepth { stack.removeFirst(stack.count - maxUndoDepth) }
                undoStacks[map.id] = stack
                redoStacks[map.id] = []
            }
        }
        do {
            let saved = try repository.saveMap(map)
            if let idx = maps.firstIndex(where: { $0.id == saved.id }) {
                maps[idx] = saved
            }
        } catch {
            if let idx = maps.firstIndex(where: { $0.id == map.id }) {
                maps[idx] = map
            }
            showError(error)
        }
    }

    private func showError(_ error: Error) {
        appState?.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
    }
}
