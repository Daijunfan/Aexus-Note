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

    @Published public private(set) var documents: [MindMapDocument] = []
    @Published public var activeDocumentId: UUID? = nil {
        didSet {
            if oldValue != activeDocumentId {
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
    @Published public var isFormatInspectorVisible: Bool = true
    @Published public var isCommandPalettePresented: Bool = false
    @Published public var isTemplateSheetPresented: Bool = false
    @Published public var relationshipSourceNodeId: UUID? = nil
    @Published public var statusToastMessage: String? = nil

    // Undo / Redo per active document
    private var undoStack: [MindMapDocument] = []
    private var redoStack: [MindMapDocument] = []
    private let maxUndoDepth = 50
    private var hasBootstrapped = false

    // Format Painter clipboard (`⌥⌘C` / `⌥⌘V`)
    public struct StyleClipboard: Equatable, Sendable {
        public let shapeHex: String?
        public let colorHex: String?
        public let marker: MindMapMarker?
        public let stickerRaw: String?
        public let labels: [String]
    }
    @Published public var styleClipboard: StyleClipboard? = nil

    // MARK: - Cross-Space Integration Callbacks (Wired by Manager / AppState)

    /// Invoked when user clicks "Create / Bind Note" on a mind-map topic; returns the Note UUID.
    public var onBindOrCreateNoteForNode: ((MindMapDocument, MindMapNodeModel) -> UUID?)?
    /// Invoked to jump directly to an existing Note in the Note Editor.
    public var onNavigateToNote: ((UUID) -> Void)?
    /// Invoked to jump directly to a MarginNote Study excerpt (`studyDocId, excerptId, pageIndex`).
    public var onNavigateToStudyExcerpt: ((_ studyDocId: UUID?, _ excerptId: UUID, _ pageIndex: Int?) -> Void)?
    /// Invoked to jump directly to a Notion BlockPage.
    public var onNavigateToBlockPage: ((UUID) -> Void)?
    /// Invoked when user exports a MindMap as a rich Note (`(document, markdownOutline) -> createdNoteId`).
    public var onExportToNote: ((MindMapDocument, String) -> UUID?)?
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
        return MindMapTreeLayoutEngine.layout(document: doc, canvasSize: canvasViewportSize)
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
        var matches = Set<UUID>()
        for n in doc.nodes {
            if n.title.lowercased().contains(q)
                || n.noteText.lowercased().contains(q)
                || (n.quoteText?.lowercased().contains(q) == true)
                || n.labels.contains(where: { $0.lowercased().contains(q) }) {
                matches.insert(n.id)
            }
        }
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
        requestFitToScreen()
    }

    // MARK: - Document-Level CRUD

    @discardableResult
    public func createNewDocument(
        title: String = "Untitled Mind Map",
        structure: MindMapStructure = .mindMap,
        themeId: String = "classicPaper",
        folderId: UUID? = nil
    ) -> MindMapDocument {
        let rootId = UUID()
        var doc = MindMapDocument(
            id: UUID(),
            title: title,
            icon: structure.systemImage,
            folderId: folderId,
            structureRaw: structure.rawValue,
            themeId: themeId,
            rootNodeId: rootId,
            nodes: [
                MindMapNodeModel(id: rootId, parentId: nil, title: title)
            ]
        )
        _ = doc.addChildTopic(to: rootId, title: "Main Topic 1", preferredSide: .right)
        _ = doc.addChildTopic(to: rootId, title: "Main Topic 2", preferredSide: .right)
        _ = doc.addChildTopic(to: rootId, title: "Main Topic 3", preferredSide: .left)
        doc.normalizeTreeInvariants()
        return persistAndInsert(doc, makeActive: true)
    }

    @discardableResult
    public func createFromTemplate(_ template: MindMapBuiltInTemplate, folderId: UUID? = nil) -> MindMapDocument {
        let doc = template.instantiateDocument(folderId: folderId)
        showToast("Created \"\(template.title)\"")
        return persistAndInsert(doc, makeActive: true)
    }

    public func duplicateDocument(id: UUID) {
        if let repository, let cloned = try? repository.duplicateDocument(id: id) {
            reloadDocuments()
            selectDocument(cloned.id)
            showToast("Duplicated mind map")
            return
        }
        guard let source = documents.first(where: { $0.id == id }) else { return }
        var copy = source
        copy.id = UUID()
        copy.title = "\(source.title) Copy"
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
           documents[idx].nodes[rootIdx].title == "Untitled Mind Map" || documents[idx].nodes[rootIdx].title.isEmpty {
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

    // MARK: - Cross-Module Bridges (MarginNote Study & Apple Notes)

    @discardableResult
    public func createMindMapFromNote(note: Note) -> MindMapDocument {
        let compiled = MindMapInteropCodec.compileFromNote(note)
        let saved = persistAndInsert(compiled, makeActive: true)
        syncCrossLinks(for: saved)
        showToast("Compiled mind map from \"\(saved.title)\"")
        return saved
    }

    @discardableResult
    public func appendExcerptsToMindMap(
        documentTitle: String,
        studyDocId: UUID? = nil,
        excerpts: [StudyExcerpt],
        targetDocumentId: UUID? = nil
    ) -> MindMapDocument {
        let items: [MindMapExcerptImportItem] = excerpts.map { ex in
            MindMapExcerptImportItem(
                excerptId: ex.id,
                parentExcerptId: ex.parentId,
                title: ex.displayTitle,
                quoteText: ex.quoteText,
                commentText: ex.commentText,
                pageIndex: ex.pageIndex,
                colorHex: ex.colorHex,
                tags: ex.tags,
                linkedNoteId: ex.linkedNoteId
            )
        }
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
                title: documentTitle.isEmpty ? "Study Synthesis Map" : documentTitle,
                icon: "book.pages",
                structureRaw: MindMapStructure.mindMap.rawValue,
                themeId: "dawnPaper",
                rootNodeId: rootId,
                nodes: [MindMapNodeModel(id: rootId, parentId: nil, title: documentTitle.isEmpty ? "Study Synthesis" : documentTitle)],
                linkedStudyDocId: studyDocId
            )
        }

        var excerptToNodeId: [UUID: UUID] = [:]
        for n in targetDoc.nodes {
            if let exId = n.linkedStudyExcerptId {
                excerptToNodeId[exId] = n.id
            }
        }

        // Two-pass import preserving parent-child excerpt hierarchy
        for item in excerpts {
            if let existingNodeId = excerptToNodeId[item.excerptId],
               let nIdx = targetDoc.indexOfNode(id: existingNodeId) {
                targetDoc.nodes[nIdx].title = item.title
                targetDoc.nodes[nIdx].quoteText = item.quoteText.isEmpty ? nil : item.quoteText
                targetDoc.nodes[nIdx].noteText = item.commentText
                targetDoc.nodes[nIdx].sourcePageIndex = item.pageIndex
                targetDoc.nodes[nIdx].colorHex = item.colorHex
                targetDoc.nodes[nIdx].labels = item.tags
                continue
            }
            let created = targetDoc.addChildTopic(
                to: targetDoc.rootNodeId,
                title: item.title,
                noteText: item.commentText,
                colorHex: item.colorHex,
                labels: item.tags,
                linkedNoteId: item.linkedNoteId,
                linkedStudyDocumentId: studyDocId,
                linkedStudyExcerptId: item.excerptId,
                sourcePageIndex: item.pageIndex,
                quoteText: item.quoteText.isEmpty ? nil : item.quoteText
            )
            excerptToNodeId[item.excerptId] = created.id
        }

        for item in excerpts {
            if let pExId = item.parentExcerptId,
               let myNodeId = excerptToNodeId[item.excerptId],
               let parentNodeId = excerptToNodeId[pExId] {
                _ = targetDoc.reparentNode(nodeId: myNodeId, newParentId: parentNodeId)
            }
        }

        targetDoc.normalizeTreeInvariants()
        let saved = persistAndInsert(targetDoc, makeActive: true)
        syncCrossLinks(for: saved)
        showToast("Synced \(excerpts.count) study excerpt\(excerpts.count == 1 ? "" : "s") to Mind Map")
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
            showToast("Bound topic to Note")
        }
    }

    public func bindExistingNote(_ noteId: UUID, to nodeId: UUID) {
        mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId) {
                draft.nodes[idx].linkedNoteId = noteId
            }
        }
        showToast("Linked topic to Note")
    }

    public func unbindNote(from nodeId: UUID) {
        mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId) {
                draft.nodes[idx].linkedNoteId = nil
            }
        }
    }

    public func exportActiveMindMapToNote() {
        guard let doc = activeDocument else { return }
        let md = MindMapInteropCodec.exportMarkdownOutline(document: doc)
        if let noteId = onExportToNote?(doc, md) {
            mutateActiveDocument { draft in
                draft.linkedNoteId = noteId
            }
            showToast("Exported Mind Map to Notes")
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
            let child = draft.addChildTopic(to: parentId, title: "Subtopic")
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
            let sib = draft.addSiblingTopic(after: anchorId, title: anchorId == draft.rootNodeId ? "Main Topic" : "Subtopic")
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
            let fl = draft.addFloatingTopic(title: "Floating Topic", at: MindMapPoint(pt))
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
        guard !deletable.isEmpty else { return }
        let nextFocus = doc.node(id: deletable.first!)?.parentId ?? doc.rootNodeId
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
                MindMapBoundary(rootNodeId: rootId, nodeIds: extraIds, title: "Group", colorHex: "#3B82F6")
            )
        }
        showToast("Added Boundary")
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
                _ = draft.addChildTopic(to: parentId, title: "Point 1")
            }
            draft.annotations.summaries.append(
                MindMapSummary(parentNodeId: parentId, title: "Key Takeaway", colorHex: "#8B5CF6")
            )
        }
        showToast("Added Curly-Brace Summary")
    }

    public func beginRelationshipLinking() {
        guard let fid = focusedNodeId ?? activeDocument?.rootNodeId else { return }
        relationshipSourceNodeId = fid
        showToast("Click another topic to connect Relationship")
    }

    public func addRelationship(from sourceId: UUID, to targetId: UUID, label: String = "Related") {
        guard sourceId != targetId else { return }
        mutateActiveDocument { draft in
            draft.annotations.relationships.append(
                MindMapRelationship(sourceNodeId: sourceId, targetNodeId: targetId, label: label, colorHex: "#F97316")
            )
        }
        showToast("Connected cross-branch Relationship")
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
        showToast("Copied topic style")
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
        showToast("Pasted topic style")
    }

    // MARK: - Viewport Camera Controls

    public func requestFitToScreen() {
        fitRequestToken = UUID()
    }

    public func fitViewport(in canvasSize: CGSize) {
        guard canvasSize.width > 40, canvasSize.height > 40 else { return }
        let snap = activeLayout
        let bounds = snap.worldBounds
        let scaleX = (canvasSize.width * 0.86) / max(160, bounds.width)
        let scaleY = (canvasSize.height * 0.84) / max(120, bounds.height)
        let clampedScale = min(1.15, max(0.38, min(scaleX, scaleY)))
        canvasScale = clampedScale
        canvasOffset = CGSize(
            width: -bounds.midX * clampedScale,
            height: -bounds.midY * clampedScale
        )
    }

    public func zoomBy(factor: CGFloat) {
        let next = min(2.4, max(0.30, canvasScale * factor))
        canvasScale = next
    }

    public func resetZoom() {
        fitViewport(in: canvasViewportSize)
    }

    // MARK: - Native File Import / Export Panels

    public func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Mind Map (.xmind, .opml, .md)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText, .xml, .data]
        if let xmindType = UTType(filenameExtension: "xmind") { types.insert(xmindType, at: 0) }
        if let opmlType = UTType(filenameExtension: "opml") { types.insert(opmlType, at: 1) }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent

        let imported: MindMapDocument?
        switch ext {
        case "xmind":
            imported = MindMapInteropCodec.importXmindData(data, fallbackTitle: baseName)
        case "opml", "xml":
            let str = String(data: data, encoding: .utf8) ?? ""
            imported = MindMapInteropCodec.importOPML(str, fallbackTitle: baseName)
        default:
            let str = String(data: data, encoding: .utf8) ?? ""
            imported = MindMapInteropCodec.importMarkdownOutline(str, fallbackTitle: baseName)
        }

        if let doc = imported {
            persistAndInsert(doc, makeActive: true)
            showToast("Imported \"\(doc.title)\"")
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
            case .xmind: return "XMind Workbook (.xmind)"
            case .opml: return "OPML 2.0 Outline (.opml)"
            case .markdown: return "Markdown Document (.md)"
            case .svg: return "Vector Diagram (.svg)"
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
        panel.title = "Export \(kind.title)"
        let safeName = doc.title.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safeName).\(kind.ext)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        switch kind {
        case .xmind:
            if let data = MindMapInteropCodec.exportXmindData(document: doc) {
                try? data.write(to: url)
                showToast("Exported .xmind workbook")
            }
        case .opml:
            let xml = MindMapInteropCodec.exportOPML(document: doc)
            try? xml.data(using: .utf8)?.write(to: url)
            showToast("Exported .opml outline")
        case .markdown:
            let md = MindMapInteropCodec.exportMarkdownOutline(document: doc)
            try? md.data(using: .utf8)?.write(to: url)
            showToast("Exported Markdown outline")
        case .svg:
            let svg = MindMapInteropCodec.exportSVG(document: doc)
            try? svg.data(using: .utf8)?.write(to: url)
            showToast("Exported Vector SVG")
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
            if let nId = node.linkedNoteId {
                outgoing.append((.note, nId, nil, node.id.uuidString))
            }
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
        statusToastMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.statusToastMessage == message {
                self.statusToastMessage = nil
            }
        }
    }
}
