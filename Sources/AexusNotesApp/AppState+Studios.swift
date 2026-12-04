import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace
import AexusStudy

@MainActor
extension AppState {
    // MARK: - VS Code Sidebar Activity Rail & Panel State

    func wireIntegratedStudios() {
        blockWorkspaceStore.onLibraryChanged = { [weak self] in self?.reloadPageTree() }
        blockWorkspaceStore.onPageLifecycleChanged = { [weak self] in self?.reloadAll() }
        blockWorkspaceStore.onDuplicatePageTree = { [weak self] id in
            self?.duplicatePageTree(.init(kind: .notion, id: id))?.id
        }
        blockWorkspaceStore.onPageMetadataChanged = { [weak self] page in
            _ = self?.pageLibraryStore.updateMetadata(
                for: .init(kind: .notion, id: page.id),
                title: page.title,
                icon: page.icon
            )
        }
        // 1. MarginNote Study Studio <-> Notes & MindMaps
        studyStore.onActivateStudyCenter = { [weak self] in
            self?.sidebarStore.centerMode = .studyStudio
        }
        studyStore.onOpenLinkedNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        studyStore.onOpenLinkedMindMap = { [weak self] mapId in
            self?.openMindMapStudio(documentId: mapId)
        }
        studyStore.onOpenLinkedMindMapNode = { [weak self] mapId, nodeId in
            self?.openMindMapStudio(documentId: mapId, nodeId: nodeId)
        }
        studyStore.onSendExcerptToNote = { [weak self] excerpt in
            guard let self, let study = self.studyStore.repository else { return }
            do {
                let destination = try self.withNativeWriteBarrier {
                    try StudyWorkspaceBridge(study: study).note(
                        excerptId: excerpt.id, notes: self.requireRepository(), folderId: self.defaultFolderId
                    )
                }
                guard let destination else { return }
                self.studyStore.reloadActiveDocumentDetails()
                if destination.created { self.reloadAll() }
                self.navigateToNote(id: destination.note.id)
            } catch {
                self.showToast(L10n.t("无法创建摘录笔记：\(error.localizedDescription)", "Could not create excerpt note: \(error.localizedDescription)"), icon: "exclamationmark.triangle", isError: true)
            }
        }
        studyStore.onSendExcerptToMindMap = { [weak self] doc, excerptId in
            guard let self, let study = self.studyStore.repository else { return }
            do {
                guard let destination = try StudyWorkspaceBridge(study: study).mindMap(documentId: doc.id, excerptId: excerptId) else { return }
                self.studyStore.reloadAll()
                self.mindMapStore.bootstrapIfNeeded()
                self.mindMapStore.reloadDocuments()
                self.openMindMapStudio(documentId: destination.map.id, nodeId: destination.topic?.id)
            } catch {
                self.showToast(L10n.t("无法同步阅读摘录：\(error.localizedDescription)", "Could not sync reader excerpt: \(error.localizedDescription)"), icon: "exclamationmark.triangle", isError: true)
            }
        }

        // 2. Notion Block Workspace <-> Notes, Study & MindMaps
        blockWorkspaceStore.onOpenNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        blockWorkspaceStore.onSyncPageToNote = { [weak self] pageId, fallbackFolderId in
            guard let self, let pages = self.blockWorkspaceStore.pageRepository else {
                throw BlockPageRepositoryError.pageNotFound(pageId)
            }
            return try self.withNativeWriteBarrier {
                let note = try BlockWorkspaceBridge(pages: pages).syncNote(
                    pageId: pageId, notes: self.requireRepository(), fallbackFolderId: self.defaultFolderId ?? fallbackFolderId
                )
                _ = self.retireDurableNativeNoteOverlay(noteId: note.id)
                self.markNoteCatalogMutation(for: note.id)
                self.reloadAll()
                return note
            }
        }
        blockWorkspaceStore.onOpenMindMap = { [weak self] mapId in
            self?.openMindMapStudio(documentId: mapId)
        }
        blockWorkspaceStore.onCreateMindMapDocument = { [weak self] mapDoc in
            guard let self else { return }
            self.mindMapStore.bootstrapIfNeeded()
            self.mindMapStore.reloadDocuments()
            self.openMindMapStudio(documentId: mapDoc.id)
            self.showToast(L10n.t("已生成思维导图“\(mapDoc.title)”", "Generated Mind Map \"\(mapDoc.title)\""), icon: "arrow.triangle.branch")
        }
        blockWorkspaceStore.onSendPageToStudy = { [weak self] page in
            guard let self else { return }
            self.studyStore.bootstrapIfNeeded()
            let md = self.blockWorkspaceStore.markdownText(for: page)
            let safeName = page.displayTitle.replacingOccurrences(of: "/", with: "-")
            let tmpURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safeName.isEmpty ? "BlockPage" : safeName)-\(page.id.uuidString.prefix(6)).md")
            if (try? md.write(to: tmpURL, atomically: true, encoding: .utf8)) != nil,
               let studyDoc = try? self.studyStore.importDocument(from: tmpURL, copyToLibrary: true) {
                try? FileManager.default.removeItem(at: tmpURL)
                _ = try? self.crossLinkRepository.link(
                    sourceKind: .blockPage,
                    sourceId: page.id,
                    targetKind: .studyDocument,
                    targetId: studyDoc.id,
                    relation: .compiledTo
                )
                self.openStudyStudio(documentId: studyDoc.id)
                self.showToast(L10n.t("已在超级阅读器中打开“\(page.displayTitle)”", "Opened \"\(page.displayTitle)\" in Super Reader"), icon: "book.pages")
            }
        }
        blockWorkspaceStore.onOpenStudyExcerpt = { [weak self] docId, excerptId, pageIndex in
            self?.openStudyStudio(documentId: docId, excerptId: excerptId, pageIndex: pageIndex)
        }

        // 3. XMind MindMap Studio <-> Notes, Study & Block Workspace
        mindMapStore.onActivateStudio = { [weak self] in
            self?.sidebarStore.centerMode = .mindmapStudio
        }
        mindMapStore.onNavigateToNote = { [weak self] noteId in
            self?.navigateToNote(id: noteId)
        }
        mindMapStore.onNavigateToBlockPage = { [weak self] pageId in
            self?.openBlockWorkspace(pageId: pageId)
        }
        mindMapStore.onNavigateToStudyExcerpt = { [weak self] docId, excerptId, pageIndex in
            self?.openStudyStudio(documentId: docId, excerptId: excerptId, pageIndex: pageIndex)
        }
        mindMapStore.onBindOrCreateNoteForNode = { [weak self] _, node in
            guard let self, let repo = self.repository else { return nil }
            guard self.flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return nil }
            if let existingId = node.linkedNoteId {
                do {
                    if try self.hydrateNoteForAction(id: existingId) != nil {
                        guard self.navigateToNoteReportingSuccess(id: existingId) else { return nil }
                        return existingId
                    }
                } catch {
                    self.showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
                    return nil
                }
            }
            let title = node.displayTitle
            let md = node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "# \(title)\n\n"
                : "# \(title)\n\n\(node.noteText)"
            let parsedDoc = self.importExportService.parseMarkdown(md)
            self.markNoteCatalogMutation()
            guard let created = try? repo.createNote(inFolder: self.defaultFolderId, title: title, document: parsedDoc) else {
                return nil
            }
            self.reloadAll()
            self.showToast(L10n.t("已为主题绑定笔记“\(created.title)”", "Bound topic to Note \"\(created.title)\""), icon: "link.badge.plus")
            return created.id
        }
        mindMapStore.onExportToNote = { [weak self] map, content in
            guard let self, let repository = self.mindMapStore.repository else { return nil }
            do {
                let note = try self.withNativeWriteBarrier {
                    self.markNoteCatalogMutation()
                    let created = try repository.createCompiledNote(from: map, content: content)
                    self.reloadAll()
                    return created
                }
                guard self.navigateToNoteReportingSuccess(id: note.id) else { return nil }
                self.showToast(L10n.t("已从导图生成笔记", "Created note from Mind Map"), icon: "doc.text")
                return note.id
            } catch {
                self.showToast(L10n.t("无法从导图生成笔记：\(error.localizedDescription)", "Could not create note from Mind Map: \(error.localizedDescription)"), icon: "exclamationmark.triangle", isError: true)
                return nil
            }
        }
    }

    public func openStudyStudio(
        documentId: UUID? = nil,
        excerptId: UUID? = nil,
        pageIndex: Int? = nil,
        expandSidebar: Bool = true
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        studyStore.bootstrapIfNeeded()
        if let documentId {
            studyStore.selectDocument(documentId)
        } else if let excerptId,
                  let foundDoc = (try? studyStore.repository?.fetchExcerpt(id: excerptId))?.documentId {
            studyStore.selectDocument(foundDoc)
        }
        isFocusMode = false
        performBatchedSidebarUpdate {
            activeSidebarTab = .study
            sidebarStore.centerMode = .studyStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
        if let excerptId {
            studyStore.jumpToExcerpt(id: excerptId)
        } else if let pageIndex {
            studyStore.scrollToPageAndHighlight(pageIndex: pageIndex, rect: nil)
        }
    }

    public func openBlockWorkspace(
        pageId: UUID? = nil,
        databaseId: UUID? = nil,
        expandSidebar: Bool = true,
        blockId: UUID? = nil
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
        if let pageId {
            blockWorkspaceStore.selectPage(pageId, blockId: blockId)
        } else if let databaseId {
            blockWorkspaceStore.selectDatabase(databaseId)
        } else {
            pageLibraryStore.selectFolder(nil)
            pageTreeCreationDestination = nil
            blockWorkspaceStore.navigateToHome()
        }
        isFocusMode = false
        lastPagesCenterMode = .blockWorkspace
        performBatchedSidebarUpdate(rebuildWhenSelectionUnchanged: false) {
            activeSidebarTab = .explorer
            explorerScope = .tree
            sidebarStore.centerMode = .blockWorkspace
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
    }

    public static let padPreferredSubModeStorageKey = "aexus.pad.preferredSubMode.v1"

    public func openMindMapStudio(
        documentId: UUID? = nil,
        nodeId: UUID? = nil,
        expandSidebar: Bool = true
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        mindMapStore.bootstrapIfNeeded()
        if let documentId {
            mindMapStore.selectDocument(documentId)
        }
        if let nodeId {
            mindMapStore.revealNode(nodeId)
        }
        isFocusMode = false
        UserDefaults.standard.set(VisualCanvasSubMode.mindmap.rawValue, forKey: Self.padPreferredSubModeStorageKey)
        performBatchedSidebarUpdate {
            sidebarStore.visualCanvasSubMode = .mindmap
            activeSidebarTab = .mindmap
            sidebarStore.centerMode = .mindmapStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
    }

    /// Opens Pad -> Note Topology (`笔记拓扑`, KnowledgeGraphView merged into Pad).
    public func openNoteTopologyStudio(
        focusNoteId: UUID? = nil,
        expandSidebar: Bool = true
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        isFocusMode = false
        if let focusNoteId {
            sidebarStore.highlightedGraphFolderId = nil
            knowledgeGraphSession.focus(on: focusNoteId, centerCamera: true)
        }
        UserDefaults.standard.set(VisualCanvasSubMode.topology.rawValue, forKey: Self.padPreferredSubModeStorageKey)
        performBatchedSidebarUpdate {
            sidebarStore.visualCanvasSubMode = .topology
            activeSidebarTab = .graph
            sidebarStore.centerMode = .topologyStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
        rebuildSidebarSnapshot()
    }

    /// Opens the unified Pad (`Mind Map` ⇄ `Node Flow` ⇄ `Note Topology`), preserving or switching sub-mode cleanly.
    public func openVisualCanvasStudio(mode: VisualCanvasSubMode? = nil, expandSidebar: Bool = true) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        let targetMode = mode ?? sidebarStore.visualCanvasSubMode
        switch targetMode {
        case .mindmap:
            openMindMapStudio(expandSidebar: expandSidebar)
        case .diagram:
            guard openDrawioStudioReportingSuccess() else { return }
            if !expandSidebar {
                isSidebarPanelExpanded = false
            }
        case .topology:
            openNoteTopologyStudio(expandSidebar: expandSidebar)
        }
    }

    /// Switches seamlessly between `.mindmap`, `.diagram`, and `.topology` inside the unified Pad studio.
    public func switchVisualCanvasSubMode(_ mode: VisualCanvasSubMode) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: Self.padPreferredSubModeStorageKey)
        withAnimation(AexusMotion.snappySpring) {
            sidebarStore.visualCanvasSubMode = mode
        }
        let keepExpanded = isSidebarPanelExpanded
        switch mode {
        case .mindmap:
            openMindMapStudio(expandSidebar: keepExpanded)
        case .diagram:
            guard openDrawioStudioReportingSuccess() else { return }
            isSidebarPanelExpanded = keepExpanded
        case .topology:
            openNoteTopologyStudio(expandSidebar: keepExpanded)
        }
    }

    public func generateMindMapFromNote(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let latest = resolveNoteForStudioAction(note) else { return }
        mindMapStore.bootstrapIfNeeded()
        let mapDoc = mindMapStore.createMindMapFromNote(note: latest)
        _ = try? crossLinkRepository.link(
            sourceKind: .note,
            sourceId: latest.id,
            targetKind: .mindMap,
            targetId: mapDoc.id,
            relation: .compiledTo
        )
        refreshActiveNoteContext(forTargetNoteId: latest.id)
        openMindMapStudio(documentId: mapDoc.id)
        showToast(L10n.t("已生成思维导图“\(mapDoc.title)”", "Generated Mind Map \"\(mapDoc.title)\""), icon: "arrow.triangle.branch")
    }

    public func convertNoteToBlockPage(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let latest = resolveNoteForStudioAction(note) else { return }
        blockWorkspaceStore.bootstrapIfNeeded()
        let page = blockWorkspaceStore.importPageFromNote(latest, selectImmediately: true)
        refreshActiveNoteContext(forTargetNoteId: latest.id)
        openBlockWorkspace(pageId: page.id)
        showToast(L10n.t("已在块页面中打开“\(page.displayTitle)”", "Opened \"\(page.displayTitle)\" in Block Pages"), icon: "square.grid.2x2")
    }

    public func sendNoteToStudyStudio(_ note: Note) {
        guard !note.isDeleted, isNoteUnlocked(note.id) else { return }
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        guard let latest = resolveNoteForStudioAction(note) else { return }
        studyStore.bootstrapIfNeeded()
        let md = importExportService.exportMarkdown(latest)
        let safeTitle = (latest.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled-Note" : latest.title)
            .replacingOccurrences(of: "/", with: "-")
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeTitle)-\(latest.id.uuidString.prefix(6)).md")
        do {
            try md.write(to: tmpURL, atomically: true, encoding: .utf8)
            var studyDoc = try studyStore.importDocument(from: tmpURL, copyToLibrary: true)
            try? FileManager.default.removeItem(at: tmpURL)
            studyDoc.linkedNoteId = latest.id
            if let saved = try? studyStore.repository?.saveDocument(studyDoc) {
                studyDoc = saved
                studyStore.reloadAll()
            }
            _ = try? crossLinkRepository.link(
                sourceKind: .note,
                sourceId: latest.id,
                targetKind: .studyDocument,
                targetId: studyDoc.id,
                relation: .compiledTo
            )
            refreshActiveNoteContext(forTargetNoteId: latest.id)
            openStudyStudio(documentId: studyDoc.id)
            showToast(L10n.t("已在超级阅读器中打开“\(studyDoc.title)”", "Opened \"\(studyDoc.title)\" in Super Reader"), icon: "book.pages")
        } catch {
            showToast(L10n.t("发送到超级阅读器失败：\(error.localizedDescription)", "Failed to send note to Super Reader: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func openCrossLink(_ item: ResolvedCrossLinkSummary) {
        let ep = item.counterpart
        openEntityURI(AexusEntityURI(kind: ep.kind, entityId: ep.entityId, subId: ep.subId))
    }

    public func openEntityURI(_ uri: AexusEntityURI) {
        switch uri.kind {
        case .note:
            navigateToNote(id: uri.entityId)
            editorCommandController.segmentScrollTarget = nil
            if let sub = uri.subId, let anchorId = UUID(uuidString: sub) {
                if note(for: uri.entityId)?.document.segments.contains(where: { $0.id == anchorId }) == true {
                    editorCommandController.segmentScrollTarget = NoteSegmentScrollTarget(noteId: uri.entityId, segmentId: anchorId)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                    guard let self, self.selectedNoteId == uri.entityId else { return }
                    self.editorCommandController.scrollToParagraphId = anchorId
                }
            }
        case .studyDocument:
            let excerptUUID = uri.subId.flatMap(UUID.init(uuidString:))
            openStudyStudio(documentId: uri.entityId, excerptId: excerptUUID, pageIndex: uri.pageIndex)
        case .studyExcerpt:
            openStudyStudio(documentId: nil, excerptId: uri.entityId, pageIndex: uri.pageIndex)
        case .studyFlashcard:
            navigateToCrossLinkEntity(kind: .studyFlashcard, id: uri.entityId)
        case .blockPage:
            openBlockWorkspace(pageId: uri.entityId, blockId: uri.subId.flatMap(UUID.init(uuidString:)))
        case .workspaceDatabase:
            openBlockWorkspace(databaseId: uri.entityId)
        case .workspaceItem:
            navigateToCrossLinkEntity(kind: .workspaceItem, id: uri.entityId)
        case .mindMap, .mindMapNode:
            guard let target = mindMapStore.resolveLinkTarget(uri.endpoint) else {
                let title = uri.subId != nil || uri.kind == .mindMapNode ? L10n.t("思维导图主题不可用", "Mind map topic unavailable") : L10n.t("思维导图不可用", "Mind map unavailable")
                showToast(title, icon: "exclamationmark.triangle.fill", isError: true)
                return
            }
            openMindMapStudio(documentId: target.documentId, nodeId: target.topicId)
        case .drawioDiagram:
            if let pageId = uri.drawioPageId {
                openDrawioStudio(diagramId: uri.entityId, pageId: pageId, cellId: uri.subId)
                return
            }
            let anchor = uri.subId?.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false) ?? []
            let pageId = anchor.count == 2 ? String(anchor[0]) : nil
            let cellId = anchor.last.flatMap { $0.isEmpty ? nil : String($0) }
            openDrawioStudio(diagramId: uri.entityId, pageId: pageId, cellId: cellId)
        }
    }

    public func selectSidebarTab(_ tab: SidebarActivityTab) {
        if tab == .workspace {
            openBlockWorkspace()
            return
        }
        let isNotesTagsSwitch = (activeSidebarTab == .explorer && tab == .tagsAndSmart)
            || (activeSidebarTab == .tagsAndSmart && tab == .explorer)
        let canReuseSnapshot = isNotesTagsSwitch && !isFocusMode && viewMode == .list
            && sidebarStore.centerMode == .noteEditor && lastPagesCenterMode == .noteEditor
            && !sidebarStore.isSearchActive && liveDraftDocuments.isEmpty && liveDraftMetadata.isEmpty
            && !smartFolders.contains(where: SidebarStore.usesCurrentTime)
            && !indexedTasks.contains { !$0.isChecked && $0.dueDate != nil }
        if sidebarStore.centerMode == .drawioStudio && tab != .drawio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        if isFocusMode {
            isFocusMode = false
            activeSidebarTab = tab
            withAnimation(AexusMotion.panelSpring) {
                isSidebarPanelExpanded = true
            }
        } else if activeSidebarTab == tab && isSidebarPanelExpanded {
            if tab == .study && sidebarStore.centerMode != .studyStudio {
                studyStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .studyStudio
                return
            }
            if tab == .mindmap && sidebarStore.centerMode != .mindmapStudio {
                mindMapStore.bootstrapIfNeeded()
                UserDefaults.standard.set(VisualCanvasSubMode.mindmap.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .mindmap
                sidebarStore.centerMode = .mindmapStudio
                return
            }
            if tab == .drawio && sidebarStore.centerMode != .drawioStudio {
                drawioStore.bootstrapIfNeeded()
                UserDefaults.standard.set(VisualCanvasSubMode.diagram.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .diagram
                sidebarStore.centerMode = .drawioStudio
                return
            }
            if tab == .graph && sidebarStore.centerMode != .topologyStudio {
                UserDefaults.standard.set(VisualCanvasSubMode.topology.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .topology
                sidebarStore.centerMode = .topologyStudio
                rebuildSidebarSnapshot()
                return
            }
            withAnimation(AexusMotion.panelSpring) {
                isSidebarPanelExpanded = false
            }
            return
        } else {
            activeSidebarTab = tab
            withAnimation(AexusMotion.panelSpring) {
                isSidebarPanelExpanded = true
            }
        }

        performBatchedSidebarUpdate(rebuildWhenSelectionUnchanged: !canReuseSnapshot) {
            switch tab {
            case .study:
                studyStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .studyStudio
            case .workspace:
                break
            case .mindmap:
                mindMapStore.bootstrapIfNeeded()
                UserDefaults.standard.set(VisualCanvasSubMode.mindmap.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .mindmap
                sidebarStore.centerMode = .mindmapStudio
            case .drawio:
                drawioStore.bootstrapIfNeeded()
                UserDefaults.standard.set(VisualCanvasSubMode.diagram.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .diagram
                sidebarStore.centerMode = .drawioStudio
            case .attachments:
                sidebarStore.centerMode = .noteEditor
                if viewMode != .attachments {
                    viewMode = .attachments
                }
            case .graph:
                UserDefaults.standard.set(VisualCanvasSubMode.topology.rawValue, forKey: Self.padPreferredSubModeStorageKey)
                sidebarStore.visualCanvasSubMode = .topology
                sidebarStore.centerMode = .topologyStudio
            case .explorer:
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                if selectedDestination == .recentlyDeleted {
                    switch explorerScope {
                    case .tree, .all:
                        selectedDestination = .allNotes
                    case .quick:
                        selectedDestination = .quickNotes
                    case .locked:
                        selectedDestination = .locked
                    }
                }
                sidebarStore.centerMode = lastPagesCenterMode
            case .tagsAndSmart:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                if case .smartFolder = selectedDestination {
                    // Keep active Smart Folder selected.
                } else {
                    selectedDestination = .allNotes
                }
                if isSearchActive {
                    clearSearch()
                }
            case .trash:
                sidebarStore.centerMode = .noteEditor
                if viewMode == .attachments || viewMode == .graph {
                    viewMode = .list
                }
                selectedTags.removeAll()
                selectedDestination = .recentlyDeleted
                let firstDeletedId = recentlyDeletedNoteSummaries.first?.id
                selectedNoteId = firstDeletedId
                selectedNoteIds = firstDeletedId.map { [$0] } ?? []
            }
        }
    }

    public func setExplorerScope(_ scope: ExplorerScope) {
        performBatchedSidebarUpdate {
            sidebarStore.centerMode = .noteEditor
            explorerScope = scope
            if viewMode == .attachments || viewMode == .graph {
                viewMode = .list
            }
            switch scope {
            case .tree:
                if selectedDestination == .recentlyDeleted {
                    selectedDestination = .allNotes
                }
            case .all:
                if isSearchActive {
                    clearSearch()
                }
                selectedDestination = .allNotes
            case .quick:
                if isSearchActive {
                    clearSearch()
                }
                selectedDestination = .quickNotes
            case .locked:
                if isSearchActive {
                    clearSearch()
                }
                selectedTags.removeAll()
                selectedDestination = .locked
            }
        }
    }

    public func toggleSidebarPanel() {
        columnVisibility = .all
        withAnimation(AexusMotion.panelSpring) {
            if isFocusMode {
                isFocusMode = false
                isSidebarPanelExpanded = true
                return
            }
            isSidebarPanelExpanded.toggle()
        }
    }

    private func resolveNoteForStudioAction(_ supplied: Note) -> Note? {
        do {
            return try hydrateNoteForAction(id: supplied.id) ?? supplied
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
            return nil
        }
    }

}
