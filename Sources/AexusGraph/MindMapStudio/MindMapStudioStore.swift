import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - MindMap Studio Observable Store (`@MainActor`)

@MainActor
public final class MindMapStudioStore: ObservableObject {
    public let database: DatabaseManager?
    public let repository: MindMapRepository?
    public let crossLinkRepository: CrossLinkRepository?

    @Published public private(set) var documents: [MindMapDocument] = [] {
        didSet {
            documentRevision &+= 1
        }
    }
    @Published public var activeDocumentId: UUID? = nil {
        didSet {
            if oldValue != activeDocumentId {
                documentRevision &+= 1
                handleActiveDocumentChanged()
            }
        }
    }

    @Published public var activeSubMode: MindMapStudioSubMode = .map
    @Published public var selectedNodeIds: Set<UUID> = []
    @Published public var focusedNodeId: UUID? = nil
    @Published public var editingNodeId: UUID? = nil
    @Published public var inlineEditDraft: String = ""

    @Published public var canvasScale: CGFloat = 1.0
    @Published public var canvasOffset: CGSize = .zero
    @Published public var canvasViewportSize: CGSize = CGSize(width: 1100, height: 760)
    @Published public var fitRequestToken: UUID = UUID()

    @Published public var searchQuery: String = ""
    @Published public var isSearchBarVisible: Bool = false
    /// Default `false` per `01_PM_UX_DECISION.md` to maximize 100% pure canvas breathing room; toggles on demand with spring animation.
    @Published public var isFormatInspectorVisible: Bool = false
    /// Default `false` so Pad Mind Map opens cleanly without an oversized minimap box covering the canvas.
    @Published public var isMiniMapVisible: Bool = false
    @Published public var inspectorTab: MindMapFormatInspectorPanel.Tab = .map
    @Published public private(set) var revealRequestToken: UUID?

    public func openNoteInspector() {
        inspectorTab = .links
        withAnimation(MindMapStudioMotion.panelSpring) {
            isFormatInspectorVisible = true
        }
    }
    @Published public var isCommandPalettePresented: Bool = false
    @Published public var isTemplateSheetPresented: Bool = false
    @Published public var relationshipSourceNodeId: UUID? = nil
    @Published public var statusToastMessage: String? = nil

    // Undo / Redo per active document + O(1) 120Hz Layout & Search Snapshot Cache
    private var undoStack: [MindMapDocument] = []
    private var redoStack: [MindMapDocument] = []
    private let maxUndoDepth = 50
    private var hasBootstrapped = false
    private var documentRevision: UInt64 = 0
    private var cachedLayoutRevision: UInt64 = .max
    private var cachedLayoutViewportSize: CGSize = .zero
    private var cachedLayoutSnapshot: MindMapLayoutSnapshot? = nil
    private var cachedSearchRevision: UInt64 = .max
    private var cachedSearchQuery: String = ""
    private var cachedSearchMatches: Set<UUID> = []

    // Format Painter clipboard (`⌥⌘C` / `⌥⌘V`)
    public struct StyleClipboard: Equatable, Sendable {
        public let shapeHex: String?
        public let colorHex: String?
        public let marker: MindMapMarker?
        public let stickerRaw: String?
        public let labels: [String]
    }
    @Published public var styleClipboard: StyleClipboard? = nil

    // MARK: - Cross-Space Integration Callbacks (Wired by Manager / AppState / VisualCanvas)

    /// Invoked when user clicks "Create / Bind Note" on a mind-map topic; returns the Note UUID.
    public var onBindOrCreateNoteForNode: ((MindMapDocument, MindMapNodeModel) -> UUID?)?
    /// Invoked to jump directly to an existing Note in the Note Editor.
    public var onNavigateToNote: ((UUID) -> Void)?
    /// Invoked to jump directly to a MarginNote Study excerpt (`studyDocId, excerptId, pageIndex`).
    public var onNavigateToStudyExcerpt: ((_ studyDocId: UUID?, _ excerptId: UUID, _ pageIndex: Int?) -> Void)?
    /// Invoked to jump directly to a Notion BlockPage.
    public var onNavigateToBlockPage: ((UUID) -> Void)?
    /// Invoked when user exports a MindMap as a rich Note (`(document, markdownOutline) -> createdNoteId`).
    public var onExportToNote: ((MindMapDocument, NoteDocument) -> UUID?)?
    /// Invoked when user clicks 1-Click Convert MindMap -> Architecture Diagram (`Draw.io`).
    public var onConvertMindMapToDiagram: ((MindMapDocument) -> Void)?
    /// Invoked when clicking a map in the sidebar so centerMode switches to `.mindmapStudio`.
    public var onActivateStudio: (() -> Void)?

    public init(database: DatabaseManager? = nil) {
        self.database = database
        if let database {
            self.repository = MindMapRepository(database: database)
            self.crossLinkRepository = CrossLinkRepository(database: database)
        } else {
            self.repository = nil
            self.crossLinkRepository = nil
        }
    }

    // MARK: - Computed Active State

    public var activeDocument: MindMapDocument? {
        guard let id = activeDocumentId else { return documents.first }
        return documents.first(where: { $0.id == id }) ?? documents.first
    }

    public var activeLayout: MindMapLayoutSnapshot {
        guard let doc = activeDocument else {
            return MindMapTreeLayoutEngine.layout(document: MindMapDocument(title: "Mind Map"), canvasSize: canvasViewportSize)
        }
        if let cached = cachedLayoutSnapshot,
           cachedLayoutRevision == documentRevision,
           cachedLayoutViewportSize == canvasViewportSize {
            return cached
        }
        let computed = MindMapTreeLayoutEngine.layout(document: doc, canvasSize: canvasViewportSize)
        cachedLayoutRevision = documentRevision
        cachedLayoutViewportSize = canvasViewportSize
        cachedLayoutSnapshot = computed
        return computed
    }

    public var focusedNode: MindMapNodeModel? {
        guard let doc = activeDocument else { return nil }
        if let fid = focusedNodeId, let found = doc.node(id: fid) {
            return found
        }
        if let firstSel = selectedNodeIds.first, let found = doc.node(id: firstSel) {
            return found
        }
        return doc.rootNode
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public var searchMatchingNodeIds: Set<UUID> {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty, let doc = activeDocument else { return [] }
        if cachedSearchRevision == documentRevision && cachedSearchQuery == q {
            return cachedSearchMatches
        }
        var matches = Set<UUID>()
        for n in doc.nodes {
            if n.title.lowercased().contains(q)
                || n.noteText.lowercased().contains(q)
                || (n.quoteText?.lowercased().contains(q) == true)
                || n.labels.contains(where: { $0.lowercased().contains(q) }) {
                matches.insert(n.id)
            }
        }
        cachedSearchRevision = documentRevision
        cachedSearchQuery = q
        cachedSearchMatches = matches
        return matches
    }

    // MARK: - Lifecycle & Persistence

    public func bootstrapIfNeeded() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        reloadDocuments()
        if documents.isEmpty {
            let starter = MindMapBuiltInTemplate.quarterlyOKR.instantiateDocument()
            persistAndInsert(starter, makeActive: true)
        } else if activeDocumentId == nil {
            activeDocumentId = documents.first?.id
        }
    }

    public func reloadDocuments() {
        guard let repository else { return }
        if let fetched = try? repository.fetchAllDocuments() {
            documents = fetched
            if let current = activeDocumentId, !fetched.contains(where: { $0.id == current }) {
                activeDocumentId = fetched.first?.id
            } else if activeDocumentId == nil {
                activeDocumentId = fetched.first?.id
            }
        }
    }

    public func resolveLinkTarget(_ endpoint: CrossLinkEndpoint) -> (documentId: UUID, topicId: UUID?)? {
        guard let target = try? repository?.resolveLinkTarget(endpoint) else { return nil }
        if let index = documents.firstIndex(where: { $0.id == target.document.id }) {
            if documents[index] != target.document { documents[index] = target.document }
        } else {
            documents.append(target.document)
        }
        return (target.document.id, target.topic?.id)
    }

    public func selectDocument(_ id: UUID?) {
        guard let id else {
            activeDocumentId = nil
            return
        }
        if activeDocumentId != id {
            activeDocumentId = id
        }
        onActivateStudio?()
    }

    private func handleActiveDocumentChanged() {
        undoStack.removeAll()
        redoStack.removeAll()
        editingNodeId = nil
        relationshipSourceNodeId = nil
        if let doc = activeDocument {
            focusedNodeId = doc.rootNodeId
            selectedNodeIds = [doc.rootNodeId]
        } else {
            focusedNodeId = nil
            selectedNodeIds = []
        }
        requestFitToScreen(prioritizesTopicReadability: true)
    }

    // MARK: - Document-Level CRUD

    @discardableResult
    public func createNewDocument(
        title: String? = nil,
        structure: MindMapStructure = .mindMap,
        themeId: String = "classicPaper",
        folderId: UUID? = nil
    ) -> MindMapDocument {
        let resolvedTitle = title ?? L10n.t("未命名思维导图", "Untitled Mind Map")
        let rootId = UUID()
        var doc = MindMapDocument(
            id: UUID(),
            title: resolvedTitle,
            icon: structure.systemImage,
            folderId: folderId,
            structureRaw: structure.rawValue,
            themeId: themeId,
            rootNodeId: rootId,
            nodes: [
                MindMapNodeModel(id: rootId, parentId: nil, title: resolvedTitle)
            ]
        )
        _ = doc.addChildTopic(to: rootId, title: L10n.t("主要主题 1", "Main Topic 1"), preferredSide: .right)
        _ = doc.addChildTopic(to: rootId, title: L10n.t("主要主题 2", "Main Topic 2"), preferredSide: .right)
        _ = doc.addChildTopic(to: rootId, title: L10n.t("主要主题 3", "Main Topic 3"), preferredSide: .left)
        doc.annotations.showMiniMap = false
        doc.normalizeTreeInvariants()
        return persistAndInsert(doc, makeActive: true)
    }

    @discardableResult
    public func createFromTemplate(_ template: MindMapBuiltInTemplate, folderId: UUID? = nil) -> MindMapDocument {
        let doc = template.instantiateDocument(folderId: folderId)
        showToast(L10n.t("已创建模板「\(template.title)」", "Created from template \"\(template.title)\""))
        return persistAndInsert(doc, makeActive: true)
    }

    public func duplicateDocument(id: UUID) {
        if let repository, let cloned = try? repository.duplicateDocument(id: id) {
            reloadDocuments()
            selectDocument(cloned.id)
            showToast(L10n.t("已复制导图副本", "Duplicated mind map"))
            return
        }
        guard let source = documents.first(where: { $0.id == id }) else { return }
        var copy = source
        copy.id = UUID()
        copy.title = L10n.t("\(source.title) 副本", "\(source.title) Copy")
        persistAndInsert(copy, makeActive: true)
    }

    public func toggleFavorite(id: UUID) {
        guard let idx = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[idx].isFavorite.toggle()
        saveDocumentSnapshot(documents[idx])
        reloadDocuments()
    }

    public func renameDocument(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[idx].title = trimmed
        if let rootIdx = documents[idx].indexOfNode(id: documents[idx].rootNodeId),
           documents[idx].nodes[rootIdx].title == "Untitled Mind Map"
            || documents[idx].nodes[rootIdx].title == "未命名思维导图"
            || documents[idx].nodes[rootIdx].title.isEmpty {
            documents[idx].nodes[rootIdx].title = trimmed
        }
        saveDocumentSnapshot(documents[idx])
    }

    public func deleteDocument(id: UUID) {
        try? repository?.deleteDocument(id: id)
        documents.removeAll { $0.id == id }
        if activeDocumentId == id {
            activeDocumentId = documents.first?.id
        }
    }

    // MARK: - Cross-Module Bridges (Draw.io Visual Canvas, MarginNote Study & Apple Notes)

    /// 1-Click Diagram -> MindMap extraction inside Unified Visual Canvas Studio.
    @discardableResult
    public func createMindMapFromDrawioDiagram(
        diagram: DrawioDiagram,
        bindings: [DrawioNodeBinding] = []
    ) -> MindMapDocument {
        var compiled = MindMapInteropCodec.compileDrawioDiagramToMindMap(diagram: diagram, bindings: bindings)
        if !compiled.title.hasSuffix("导图") && !compiled.title.lowercased().contains("mind map") {
            compiled.title = L10n.t("\(compiled.title) — 导图", "\(compiled.title) — Mind Map")
        }
        let saved = persistAndInsert(compiled, makeActive: true)
        syncCrossLinks(for: saved)
        _ = try? crossLinkRepository?.link(
            sourceKind: .mindMap,
            sourceId: saved.id,
            targetKind: .drawioDiagram,
            targetId: diagram.id,
            relation: .derivedFrom
        )
        showToast(L10n.t("已从节点流图提取为思维导图（\(saved.nodes.count) 个主题）", "Extracted Mind Map from Node Flow (\(saved.nodes.count) topics)"))
        return saved
    }

    @discardableResult
    public func createMindMapFromNote(note: Note) -> MindMapDocument {
        let compiled = MindMapInteropCodec.compileFromNote(note)
        let saved = persistAndInsert(compiled, makeActive: true)
        syncCrossLinks(for: saved)
        showToast(L10n.t("已从笔记「\(saved.title)」生成导图", "Generated Mind Map from \"\(saved.title)\""))
        return saved
    }

    @discardableResult
    public func appendExcerptsToMindMap(
        documentTitle: String,
        studyDocId: UUID? = nil,
        excerpts: [StudyExcerpt],
        targetDocumentId: UUID? = nil
    ) -> MindMapDocument {
        let items = excerpts.map(MindMapExcerptImportItem.init(excerpt:))
        return appendExcerptsToMindMap(
            documentTitle: documentTitle,
            studyDocId: studyDocId ?? excerpts.first?.documentId,
            excerpts: items,
            targetDocumentId: targetDocumentId
        )
    }

    @discardableResult
    public func appendExcerptsToMindMap(
        documentTitle: String,
        studyDocId: UUID? = nil,
        excerpts: [MindMapExcerptImportItem],
        targetDocumentId: UUID? = nil
    ) -> MindMapDocument {
        var targetDoc: MindMapDocument
        if let targetId = targetDocumentId, let existing = documents.first(where: { $0.id == targetId }) {
            targetDoc = existing
        } else if let sId = studyDocId, let existingForStudy = documents.first(where: { $0.linkedStudyDocId == sId }) {
            targetDoc = existingForStudy
        } else {
            let rootId = UUID()
            targetDoc = MindMapDocument(
                id: UUID(),
                title: documentTitle.isEmpty ? L10n.t("精读综合导图", "Reader Synthesis Map") : documentTitle,
                icon: "book.pages",
                structureRaw: MindMapStructure.mindMap.rawValue,
                themeId: "dawnPaper",
                rootNodeId: rootId,
                nodes: [MindMapNodeModel(id: rootId, parentId: nil, title: documentTitle.isEmpty ? L10n.t("精读综合", "Reader Synthesis") : documentTitle)],
                linkedStudyDocId: studyDocId
            )
        }

        _ = targetDoc.mergeStudyExcerpts(excerpts, documentId: studyDocId)
        let saved = persistAndInsert(targetDoc, makeActive: true)
        syncCrossLinks(for: saved)
        showToast(L10n.t("已同步 \(excerpts.count) 条精读摘录至思维导图", "Synced \(excerpts.count) reader excerpts to Mind Map"))
        return saved
    }

    public func bindOrCreateNoteForFocusedNode() {
        guard let doc = activeDocument,
              let node = focusedNode,
              let handler = onBindOrCreateNoteForNode else { return }
        if let existingNoteId = node.linkedNoteId {
            onNavigateToNote?(existingNoteId)
            return
        }
        if let createdNoteId = handler(doc, node) {
            mutateActiveDocument { draft in
                if let idx = draft.indexOfNode(id: node.id) {
                    draft.nodes[idx].linkedNoteId = createdNoteId
                }
            }
            showToast(L10n.t("已关联主题至独立笔记", "Linked topic to note"))
        }
    }

    public func bindExistingNote(_ noteId: UUID, to nodeId: UUID) {
        mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId) {
                draft.nodes[idx].linkedNoteId = noteId
            }
        }
        showToast(L10n.t("已绑定既有笔记", "Bound existing note"))
    }

    public func unbindNote(from nodeId: UUID) {
        mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId) {
                draft.nodes[idx].linkedNoteId = nil
            }
        }
    }

    public func exportActiveMindMapToNote() {
        commitInlineEditing()
        guard let doc = activeDocument else { return }
        if onExportToNote?(doc, MindMapInteropCodec.compileToNoteDocument(doc)) != nil {
            reloadDocuments()
        }
    }

    // MARK: - Topic & Canvas Mutations (with Undo/Redo)

    public func undo() {
        guard let previous = undoStack.popLast(), let current = activeDocument else { return }
        redoStack.append(current)
        replaceActiveDocument(with: previous, recordUndo: false)
    }

    public func redo() {
        guard let next = redoStack.popLast(), let current = activeDocument else { return }
        undoStack.append(current)
        replaceActiveDocument(with: next, recordUndo: false)
    }

    public func mutateActiveDocument(_ transform: (inout MindMapDocument) -> Void) {
        guard var doc = activeDocument else { return }
        let before = doc
        transform(&doc)
        doc.normalizeTreeInvariants()
        guard doc != before else { return }
        undoStack.append(before)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
        replaceActiveDocument(with: doc, recordUndo: false)
    }

    public func selectNode(_ id: UUID, additive: Bool = false) {
        if let relationshipSource = relationshipSourceNodeId {
            relationshipSourceNodeId = nil
            if relationshipSource != id {
                addRelationship(from: relationshipSource, to: id)
                return
            }
        }
        if editingNodeId != nil && editingNodeId != id {
            commitInlineEditing()
        }
        if additive {
            if selectedNodeIds.contains(id) && selectedNodeIds.count > 1 {
                selectedNodeIds.remove(id)
            } else {
                selectedNodeIds.insert(id)
            }
            focusedNodeId = id
        } else {
            selectedNodeIds = [id]
            focusedNodeId = id
        }
    }

    public func revealNode(_ id: UUID) {
        guard let document = activeDocument, let topic = document.node(id: id) else { return }
        relationshipSourceNodeId = nil
        var parentId = topic.parentId
        var collapsedAncestors: Set<UUID> = []
        while let id = parentId, let parent = document.node(id: id) {
            if parent.isCollapsed { collapsedAncestors.insert(id) }
            parentId = parent.parentId
        }
        if !collapsedAncestors.isEmpty {
            mutateActiveDocument { draft in
                for index in draft.nodes.indices where collapsedAncestors.contains(draft.nodes[index].id) {
                    draft.nodes[index].isCollapsed = false
                }
            }
        }
        activeSubMode = .map
        selectNode(id)
        revealRequestToken = UUID()
    }

    public func centerOnFocusedNode() {
        guard let id = focusedNodeId, let frame = activeLayout.nodeFrames[id] else { return }
        canvasOffset = CGSize(width: -frame.midX * canvasScale, height: -frame.midY * canvasScale)
        revealRequestToken = nil
    }

    public func beginInlineEditing(nodeId: UUID? = nil) {
        guard let doc = activeDocument else { return }
        let targetId = nodeId ?? focusedNodeId ?? doc.rootNodeId
        guard let node = doc.node(id: targetId) else { return }
        focusedNodeId = targetId
        selectedNodeIds = [targetId]
        inlineEditDraft = node.title
        editingNodeId = targetId
    }

    public func commitInlineEditing() {
        guard let editId = editingNodeId else { return }
        let nextTitle = inlineEditDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        editingNodeId = nil
        guard !nextTitle.isEmpty else { return }
        mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: editId) {
                draft.nodes[idx].title = nextTitle
                draft.nodes[idx].updatedAt = Date()
            }
            if editId == draft.rootNodeId {
                draft.title = nextTitle
            }
        }
    }

    public func cancelInlineEditing() {
        editingNodeId = nil
    }

    public func addChildToFocused() {
        guard let doc = activeDocument else { return }
        if editingNodeId != nil { commitInlineEditing() }
        let parentId = focusedNodeId ?? doc.rootNodeId
        var createdId: UUID?
        mutateActiveDocument { draft in
            let child = draft.addChildTopic(to: parentId, title: L10n.t("子主题", "Subtopic"))
            createdId = child.id
        }
        if let cid = createdId {
            focusedNodeId = cid
            selectedNodeIds = [cid]
            beginInlineEditing(nodeId: cid)
        }
    }

    public func addSiblingToFocused() {
        guard let doc = activeDocument else { return }
        if editingNodeId != nil { commitInlineEditing() }
        let anchorId = focusedNodeId ?? doc.rootNodeId
        var createdId: UUID?
        mutateActiveDocument { draft in
            let sib = draft.addSiblingTopic(
                after: anchorId,
                title: anchorId == draft.rootNodeId ? L10n.t("主要主题", "Main Topic") : L10n.t("子主题", "Subtopic")
            )
            createdId = sib.id
        }
        if let cid = createdId {
            focusedNodeId = cid
            selectedNodeIds = [cid]
            beginInlineEditing(nodeId: cid)
        }
    }

    public func addFloatingTopic(at worldPoint: CGPoint? = nil) {
        if editingNodeId != nil { commitInlineEditing() }
        let pt = worldPoint ?? CGPoint(x: 280, y: -180)
        var createdId: UUID?
        mutateActiveDocument { draft in
            let fl = draft.addFloatingTopic(title: L10n.t("自由主题", "Floating Topic"), at: MindMapPoint(pt))
            createdId = fl.id
        }
        if let cid = createdId {
            focusedNodeId = cid
            selectedNodeIds = [cid]
            beginInlineEditing(nodeId: cid)
        }
    }

    public func deleteSelectedNodes() {
        guard let doc = activeDocument else { return }
        if editingNodeId != nil { return }
        let targets = selectedNodeIds.isEmpty ? (focusedNodeId.map { Set([$0]) } ?? []) : selectedNodeIds
        let deletable = targets.filter { $0 != doc.rootNodeId }
        guard let firstDeletable = deletable.first else { return }
        let nextFocus = doc.node(id: firstDeletable)?.parentId ?? doc.rootNodeId
        mutateActiveDocument { draft in
            for id in deletable {
                _ = draft.deleteSubtree(nodeId: id)
            }
        }
        focusedNodeId = nextFocus
        selectedNodeIds = [nextFocus]
    }

    public func toggleCollapseFocused() {
        guard let targetId = focusedNodeId else { return }
        mutateActiveDocument { draft in
            draft.toggleCollapse(nodeId: targetId)
        }
    }

    /// Spatial & structural keyboard arrow navigation (`↑` `↓` `←` `→`) across all 7 MindMap layouts and floating topics.
    public func navigateFocus(dx: Int, dy: Int) {
        guard editingNodeId == nil, (dx != 0 || dy != 0), let doc = activeDocument else { return }
        let layout = activeLayout
        let currentId = focusedNodeId ?? selectedNodeIds.first ?? doc.rootNodeId
        guard let origin = layout.nodeCenters[currentId],
              let currentNode = doc.node(id: currentId) else {
            selectNode(doc.rootNodeId)
            return
        }

        let currentSide = layout.nodeSides[currentId] ?? .center
        let dirX = CGFloat(dx)
        let dirY = CGFloat(dy)

        // 1. Sibling step along secondary axis (e.g. ↑/↓ in horizontal trees, ←/→ in orgChart/timeline)
        if let parentId = currentNode.parentId,
           let parentCenter = layout.nodeCenters[parentId] {
            let parentVecX = abs(origin.x - parentCenter.x)
            let parentVecY = abs(origin.y - parentCenter.y)
            let treeFlowsHorizontally = parentVecX >= parentVecY

            let siblingIds = doc.children(of: parentId).map(\.id).filter { sibId in
                guard sibId != currentId, !layout.hiddenNodeIds.contains(sibId) else { return false }
                return (layout.nodeSides[sibId] ?? .center) == currentSide
            }

            if treeFlowsHorizontally && dy != 0 {
                var bestSibId: UUID?
                var bestDeltaY = CGFloat.greatestFiniteMagnitude
                for sibId in siblingIds {
                    guard let c = layout.nodeCenters[sibId] else { continue }
                    let matchesDir = dy > 0 ? (c.y > origin.y + 4) : (c.y < origin.y - 4)
                    let delta = abs(c.y - origin.y)
                    if matchesDir && delta < bestDeltaY {
                        bestDeltaY = delta
                        bestSibId = sibId
                    }
                }
                if let nextSibId = bestSibId {
                    selectNode(nextSibId)
                    return
                }
            } else if !treeFlowsHorizontally && dx != 0 {
                var bestSibId: UUID?
                var bestDeltaX = CGFloat.greatestFiniteMagnitude
                for sibId in siblingIds {
                    guard let c = layout.nodeCenters[sibId] else { continue }
                    let matchesDir = dx > 0 ? (c.x > origin.x + 4) : (c.x < origin.x - 4)
                    let delta = abs(c.x - origin.x)
                    if matchesDir && delta < bestDeltaX {
                        bestDeltaX = delta
                        bestSibId = sibId
                    }
                }
                if let nextSibId = bestSibId {
                    selectNode(nextSibId)
                    return
                }
            }

            // 2. Step back toward structural parent when pressing in parent's primary direction
            let toParentX = parentCenter.x - origin.x
            let toParentY = parentCenter.y - origin.y
            let parentForward = toParentX * dirX + toParentY * dirY
            let parentLateral = abs(toParentX * dirY + toParentY * dirX)
            if parentForward > 8 && parentForward >= parentLateral * 0.65 {
                selectNode(parentId)
                return
            }
        }

        // 3. Step outward into visible children lying in the pressed direction
        var bestChildId: UUID?
        var bestChildDist = CGFloat.greatestFiniteMagnitude
        for child in doc.children(of: currentId) where !layout.hiddenNodeIds.contains(child.id) {
            guard let childCenter = layout.nodeCenters[child.id] else { continue }
            let vx = childCenter.x - origin.x
            let vy = childCenter.y - origin.y
            let forward = vx * dirX + vy * dirY
            let lateral = abs(vx * dirY + vy * dirX)
            guard forward > 8, forward >= lateral * 0.35 else { continue }
            let dist = hypot(vx, vy)
            if dist < bestChildDist {
                bestChildDist = dist
                bestChildId = child.id
            }
        }
        if let chosenChildId = bestChildId {
            selectNode(chosenChildId)
            return
        }

        // 4. Spatial directional cone fallback across cousins & floating topics
        var bestCandidateId: UUID?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for (candId, candCenter) in layout.nodeCenters where candId != currentId && !layout.hiddenNodeIds.contains(candId) {
            let vx = candCenter.x - origin.x
            let vy = candCenter.y - origin.y
            let forward = vx * dirX + vy * dirY
            let lateral = abs(vx * dirY + vy * dirX)
            guard forward > 6, lateral <= forward * 2.4 else { continue }
            let score = forward + lateral * 2.35
            if score < bestScore {
                bestScore = score
                bestCandidateId = candId
            }
        }

        if let nextId = bestCandidateId {
            selectNode(nextId)
        }
    }

    public func setStructure(_ structure: MindMapStructure) {
        mutateActiveDocument { draft in
            draft.structure = structure
            draft.icon = structure.systemImage
        }
        requestFitToScreen()
    }

    public func setTheme(_ themeId: String) {
        mutateActiveDocument { draft in
            draft.themeId = themeId
        }
    }

    public func applyDrop(draggedNodeId: UUID, onto target: MindMapDropTarget) {
        guard let doc = activeDocument, draggedNodeId != doc.rootNodeId, draggedNodeId != target.targetNodeId else { return }
        mutateActiveDocument { draft in
            switch target.zone {
            case .child:
                _ = draft.reparentNode(nodeId: draggedNodeId, newParentId: target.targetNodeId)
            case .merge:
                _ = draft.mergeNodes(primaryId: target.targetNodeId, secondaryId: draggedNodeId)
            case .before, .after:
                guard let targetNode = draft.node(id: target.targetNodeId),
                      let parentId = targetNode.parentId else {
                    _ = draft.reparentNode(nodeId: draggedNodeId, newParentId: draft.rootNodeId)
                    return
                }
                let siblings = draft.children(of: parentId).filter { $0.id != draggedNodeId }
                let baseIdx = siblings.firstIndex(where: { $0.id == target.targetNodeId }) ?? siblings.count
                let insertIdx = (target.zone == .before) ? baseIdx : (baseIdx + 1)
                let side: MindMapBranchSide? = (parentId == draft.rootNodeId) ? targetNode.preferredSide : nil
                _ = draft.reparentNode(nodeId: draggedNodeId, newParentId: parentId, insertIndex: insertIdx, preferredSide: side)
            }
        }
    }

    public func detachOrMoveFloating(nodeId: UUID, to worldPoint: CGPoint) {
        guard let doc = activeDocument, nodeId != doc.rootNodeId else { return }
        mutateActiveDocument { draft in
            _ = draft.reparentNode(nodeId: nodeId, newParentId: nil, floatingPosition: MindMapPoint(worldPoint))
        }
    }

    // MARK: - Structural Annotations Helpers

    public func addBoundaryForSelection() {
        guard let doc = activeDocument else { return }
        let rootId = focusedNodeId ?? doc.rootNodeId
        let extraIds = selectedNodeIds.count > 1 ? Array(selectedNodeIds) : []
        mutateActiveDocument { draft in
            draft.annotations.boundaries.append(
                MindMapBoundary(rootNodeId: rootId, nodeIds: extraIds, title: L10n.t("分组边界", "Boundary"), colorHex: "#3B82F6")
            )
        }
        showToast(L10n.t("已添加外框边界", "Added boundary"))
    }

    public func addSummaryForFocused() {
        guard let doc = activeDocument else { return }
        let candidate = focusedNodeId ?? doc.rootNodeId
        let parentId: UUID
        if !doc.children(of: candidate).isEmpty {
            parentId = candidate
        } else if let p = doc.node(id: candidate)?.parentId {
            parentId = p
        } else {
            parentId = doc.rootNodeId
        }
        mutateActiveDocument { draft in
            if draft.children(of: parentId).isEmpty {
                _ = draft.addChildTopic(to: parentId, title: L10n.t("要点 1", "Point 1"))
            }
            draft.annotations.summaries.append(
                MindMapSummary(parentNodeId: parentId, title: L10n.t("核心归纳", "Summary"), colorHex: "#8B5CF6")
            )
        }
        showToast(L10n.t("已添加大括号概要", "Added summary"))
    }

    public func beginRelationshipLinking() {
        guard let fid = focusedNodeId ?? activeDocument?.rootNodeId else { return }
        relationshipSourceNodeId = fid
        showToast(L10n.t("请点击目标主题以建立跨分支关联线", "Click a target topic to create a relationship"))
    }

    public func addRelationship(from sourceId: UUID, to targetId: UUID, label: String? = nil) {
        guard sourceId != targetId else { return }
        let resolvedLabel = label ?? L10n.t("关联", "Related")
        mutateActiveDocument { draft in
            draft.annotations.relationships.append(
                MindMapRelationship(sourceNodeId: sourceId, targetNodeId: targetId, label: resolvedLabel, colorHex: "#F97316")
            )
        }
        showToast(L10n.t("已建立跨分支关联线", "Added relationship"))
    }

    // MARK: - Format Painter

    public func copyFocusedStyle() {
        guard let node = focusedNode else { return }
        styleClipboard = StyleClipboard(
            shapeHex: node.shapeHex,
            colorHex: node.colorHex,
            marker: node.marker,
            stickerRaw: node.stickerRaw,
            labels: node.labels
        )
        showToast(L10n.t("已复制主题样式 (⌥⌘C)", "Copied topic style (⌥⌘C)"))
    }

    public func pasteStyleToSelection() {
        guard let clip = styleClipboard else { return }
        let targets = selectedNodeIds.isEmpty ? (focusedNodeId.map { Set([$0]) } ?? []) : selectedNodeIds
        guard !targets.isEmpty else { return }
        mutateActiveDocument { draft in
            for id in targets {
                if let idx = draft.indexOfNode(id: id) {
                    draft.nodes[idx].shapeHex = clip.shapeHex
                    draft.nodes[idx].colorHex = clip.colorHex
                    draft.nodes[idx].marker = clip.marker
                    draft.nodes[idx].stickerRaw = clip.stickerRaw
                    draft.nodes[idx].labels = clip.labels
                }
            }
        }
        showToast(L10n.t("已粘贴主题样式 (⌥⌘V)", "Pasted topic style (⌥⌘V)"))
    }

    // MARK: - Viewport Camera Controls

    public private(set) var prefersReadableFit = false

    public func requestFitToScreen(prioritizesTopicReadability: Bool = false) {
        prefersReadableFit = prioritizesTopicReadability
        fitRequestToken = UUID()
    }

    public func fitViewport(in canvasSize: CGSize, prioritizesTopicReadability: Bool = false) {
        guard canvasSize.width > 40, canvasSize.height > 40 else { return }
        let snap = activeLayout
        let bounds = snap.worldBounds
        let scaleX = (canvasSize.width * 0.88) / max(160, bounds.width)
        let scaleY = (canvasSize.height * 0.82) / max(120, bounds.height)
        let clampedScale = min(1.08, max(0.34, min(scaleX, scaleY)))
        // Only enforce a minimum readability floor on massive maps that would otherwise shrink below 44%;
        // standard and compact (960x640) windows fit 100% of topics cleanly inside the viewport without right-edge clipping.
        let readableScale: CGFloat = 0.44
        if prioritizesTopicReadability, clampedScale < readableScale, let root = activeDocument?.rootNodeId,
           let frame = snap.nodeFrames[root] {
            canvasScale = readableScale
            let left = frame.minX * canvasScale
            let right = frame.maxX * canvasScale
            let fittedX = -bounds.midX * canvasScale
            canvasOffset = CGSize(
                width: min(max(fittedX, 24 - canvasSize.width * 0.5 - left), canvasSize.width * 0.5 - 24 - right),
                height: -frame.midY * canvasScale
            )
            return
        }
        canvasScale = clampedScale
        canvasOffset = CGSize(
            width: -bounds.midX * clampedScale,
            height: -bounds.midY * clampedScale
        )
    }

    public func zoomBy(factor: CGFloat) {
        let next = min(2.4, max(0.30, canvasScale * factor))
        canvasScale = next
        let pct = Int(round(next * 100))
        showToast(L10n.t("画布缩放 \(pct)%", "Zoom \(pct)%"))
    }

    public func resetZoom() {
        fitViewport(in: canvasViewportSize)
        let pct = Int(round(canvasScale * 100))
        showToast(L10n.t("已适配全图 (\(pct)%)", "Fit to Screen (\(pct)%)"))
    }

    // MARK: - Unified Bidirectional Canvas DSL (`AexusCanvasDSL`)

    public func exportDSL() -> String {
        guard let doc = activeDocument else {
            return AexusCanvasDSL.format(CanvasDSLDocument(kind: .mindmap, title: L10n.t("未命名思维导图", "Untitled Mind Map")))
        }
        return AexusCanvasDSL.format(AexusCanvasDSL.fromMindMapDocument(doc))
    }

    public func applyExternalDocument(_ nextDoc: MindMapDocument) {
        var normalized = nextDoc
        if let current = activeDocument {
            normalized.folderId = normalized.folderId ?? current.folderId
            normalized.isFavorite = current.isFavorite
        }
        normalized.normalizeTreeInvariants()
        redoStack.removeAll()
        replaceActiveDocument(with: normalized, recordUndo: true)
        focusedNodeId = normalized.rootNodeId
        selectedNodeIds = [normalized.rootNodeId]
        requestFitToScreen()
        showToast(L10n.t("已从 DSL 应用思维导图（\(normalized.nodes.count) 主题）", "Applied Mind Map from DSL (\(normalized.nodes.count) topics)"))
    }

    @discardableResult
    public func applyDSL(_ text: String) -> Result<Void, [CanvasDSLDiagnostic]> {
        switch AexusCanvasDSL.parse(text) {
        case .failure(let diagnostics):
            return .failure(diagnostics)
        case .success(let dslDoc):
            var adjusted = dslDoc
            let trimmed = adjusted.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing = activeDocument,
               (trimmed.isEmpty || trimmed == "Untitled Canvas" || trimmed == "Untitled Mind Map" || trimmed == "未命名思维导图") {
                adjusted.title = existing.title
            }
            let converted = AexusCanvasDSL.toMindMapDocument(adjusted, existingId: activeDocument?.id)
            applyExternalDocument(converted)
            return .success(())
        }
    }

    @discardableResult
    public func createFromDSLTemplate(_ template: CanvasDSLBuiltInTemplate, folderId: UUID? = nil) -> MindMapDocument? {
        guard case .success(let dslDoc) = AexusCanvasDSL.applyTemplate(template.rawValue) else {
            return nil
        }
        var doc = AexusCanvasDSL.toMindMapDocument(dslDoc)
        doc.folderId = folderId
        let saved = persistAndInsert(doc, makeActive: true)
        focusedNodeId = saved.rootNodeId
        selectedNodeIds = [saved.rootNodeId]
        requestFitToScreen()
        showToast(L10n.t("已创建 DSL 模板「\(saved.title)」", "Created from DSL template \"\(saved.title)\""))
        return saved
    }

    // MARK: - Native File Import / Export Panels

    public func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = L10n.t("导入思维导图 (.xmind, .opml, .md, .drawio)", "Import Mind Map (.xmind, .opml, .md, .drawio)")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText, .xml, .data]
        if let xmindType = UTType(filenameExtension: "xmind") { types.insert(xmindType, at: 0) }
        if let opmlType = UTType(filenameExtension: "opml") { types.insert(opmlType, at: 1) }
        if let drawioType = UTType(filenameExtension: "drawio") { types.insert(drawioType, at: 2) }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        do {
            let document = try MindMapInteropCodec.importWorkbook(from: data, filename: url.lastPathComponent)
            let imported = persistAndInsert(document, makeActive: true)
            selectDocument(imported.id)
            showToast(L10n.t("已导入「\(imported.title)」", "Imported \"\(imported.title)\""))
        } catch {
            showToast(L10n.t("无法导入「\(url.lastPathComponent)」", "Could not import \"\(url.lastPathComponent)\""))
        }
    }

    public enum ExportKind: String, CaseIterable, Identifiable {
        case xmind
        case opml
        case markdown
        case svg

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .xmind: return L10n.t("XMind 工作簿 (.xmind)", "XMind Workbook (.xmind)")
            case .opml: return L10n.t("OPML 2.0 大纲 (.opml)", "OPML 2.0 Outline (.opml)")
            case .markdown: return L10n.t("Markdown 文档 (.md)", "Markdown Document (.md)")
            case .svg: return L10n.t("矢量图 (.svg)", "Vector Diagram (.svg)")
            }
        }
        public var ext: String {
            switch self {
            case .xmind: return "xmind"
            case .opml: return "opml"
            case .markdown: return "md"
            case .svg: return "svg"
            }
        }
    }

    public func presentExportPanel(kind: ExportKind) {
        guard let doc = activeDocument else { return }
        let panel = NSSavePanel()
        panel.title = L10n.t("导出 \(kind.title)", "Export \(kind.title)")
        let safeName = doc.title.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).\(kind.ext)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch kind {
        case .xmind:
            if let data = MindMapInteropCodec.exportXmindData(document: doc) {
                try? data.write(to: url)
                showToast(L10n.t("已导出 .xmind 工作簿", "Exported .xmind workbook"))
            }
        case .opml:
            let xml = MindMapInteropCodec.exportOPML(document: doc)
            try? xml.data(using: .utf8)?.write(to: url)
            showToast(L10n.t("已导出 .opml 大纲", "Exported .opml outline"))
        case .markdown:
            let md = MindMapInteropCodec.exportMarkdownOutline(document: doc)
            try? md.data(using: .utf8)?.write(to: url)
            showToast(L10n.t("已导出 Markdown 大纲", "Exported Markdown outline"))
        case .svg:
            let svg = MindMapInteropCodec.exportSVG(document: doc)
            try? svg.data(using: .utf8)?.write(to: url)
            showToast(L10n.t("已导出矢量 SVG", "Exported vector SVG"))
        }
    }

    // MARK: - Internal Helpers

    @discardableResult
    private func persistAndInsert(_ doc: MindMapDocument, makeActive: Bool) -> MindMapDocument {
        let saved = (try? repository?.saveDocument(doc)) ?? doc
        if let idx = documents.firstIndex(where: { $0.id == saved.id }) {
            documents[idx] = saved
        } else {
            documents.insert(saved, at: 0)
        }
        if makeActive {
            activeDocumentId = saved.id
        }
        return saved
    }

    private func replaceActiveDocument(with doc: MindMapDocument, recordUndo: Bool) {
        if recordUndo, let current = activeDocument {
            undoStack.append(current)
        }
        saveDocumentSnapshot(doc)
    }

    private func saveDocumentSnapshot(_ doc: MindMapDocument) {
        let saved = (try? repository?.saveDocument(doc)) ?? doc
        if let idx = documents.firstIndex(where: { $0.id == saved.id }) {
            documents[idx] = saved
        } else {
            documents.insert(saved, at: 0)
        }
        syncCrossLinks(for: saved)
    }

    private func syncCrossLinks(for doc: MindMapDocument) {
        guard let crossLinkRepository else { return }
        var outgoing: [(targetKind: CrossLinkEntityKind, targetId: UUID, targetSubId: String?, sourceSubId: String?)] = []
        if let nId = doc.linkedNoteId {
            outgoing.append((.note, nId, nil, nil))
        }
        if let sId = doc.linkedStudyDocId {
            outgoing.append((.studyDocument, sId, nil, nil))
        }
        for node in doc.nodes {
            if let exId = node.linkedStudyExcerptId {
                outgoing.append((.studyExcerpt, exId, nil, node.id.uuidString))
            }
            if let bpId = node.linkedBlockPageId {
                outgoing.append((.blockPage, bpId, nil, node.id.uuidString))
            }
        }
        for item in outgoing {
            _ = try? crossLinkRepository.link(
                sourceKind: .mindMap,
                sourceId: doc.id,
                sourceSubId: item.sourceSubId,
                targetKind: item.targetKind,
                targetId: item.targetId,
                targetSubId: item.targetSubId,
                relationType: CrossLinkRelationType.reference.rawValue
            )
        }
    }

    public func showToast(_ message: String) {
        withAnimation(MindMapStudioMotion.snappySpring) {
            statusToastMessage = message
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.statusToastMessage == message {
                withAnimation(MindMapStudioMotion.microHover) {
                    self.statusToastMessage = nil
                }
            }
        }
    }
}
