import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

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

        // Block Workspace <-> Notes & Pad (Node Flow)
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
        blockWorkspaceStore.onOpenDrawioDiagram = { [weak self] diagramId in
            self?.openDrawioStudio(diagramId: diagramId)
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

    /// Opens standalone **Map** (`笔记拓扑 / Note Topology`).
    public func openNoteTopologyStudio(
        focusNoteId: UUID? = nil,
        expandSidebar: Bool = true
    ) {
        guard flushPendingSavesReportingOutcome(flushDrawioCanvas: false).isDrained else { return }
        if sidebarStore.centerMode == .drawioStudio {
            drawioStore.canvasController.flushSnapshotNow()
        }
        isFocusMode = false
        topologyMapStore.bootstrapIfNeeded()
        if let focusNoteId {
            sidebarStore.highlightedGraphFolderId = nil
            knowledgeGraphSession.focus(on: focusNoteId, centerCamera: true)
        }
        performBatchedSidebarUpdate {
            activeSidebarTab = .graph
            sidebarStore.centerMode = .topologyStudio
            if expandSidebar {
                isSidebarPanelExpanded = true
            }
        }
        rebuildSidebarSnapshot()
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
        case .blockPage:
            openBlockWorkspace(pageId: uri.entityId, blockId: uri.subId.flatMap(UUID.init(uuidString:)))
        case .workspaceDatabase:
            openBlockWorkspace(databaseId: uri.entityId)
        case .workspaceItem:
            navigateToCrossLinkEntity(kind: .workspaceItem, id: uri.entityId)
        case .mindMap, .mindMapNode:
            showToast(L10n.t("思维导图功能已移除", "Mind Map is no longer available"), icon: "exclamationmark.triangle.fill", isError: true)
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
            exitFocusMode(restoreInspector: tab == .explorer || tab == .tagsAndSmart)
            activeSidebarTab = tab
            withAnimation(AexusMotion.panelSpring) {
                isSidebarPanelExpanded = true
            }
        } else if activeSidebarTab == tab && isSidebarPanelExpanded {
            if tab == .drawio && sidebarStore.centerMode != .drawioStudio {
                drawioStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .drawioStudio
                return
            }
            if tab == .graph && sidebarStore.centerMode != .topologyStudio {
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
            case .workspace:
                break
            case .drawio:
                drawioStore.bootstrapIfNeeded()
                sidebarStore.centerMode = .drawioStudio
            case .attachments:
                sidebarStore.centerMode = .noteEditor
                if viewMode != .attachments {
                    viewMode = .attachments
                }
            case .graph:
                topologyMapStore.bootstrapIfNeeded()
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
        if tab == .explorer || tab == .tagsAndSmart {
            ensureSelectedNoteMatchesNonTrashContext()
        }
    }

    func ensureSelectedNoteMatchesNonTrashContext() {
        guard selectedDestination != .recentlyDeleted, activeSidebarTab != .trash else { return }
        guard let currentId = selectedNoteId, noteSummary(for: currentId)?.isDeleted == true else { return }
        let replacementId = displayedNoteRows.first(where: { noteSummary(for: $0.id)?.isDeleted != true })?.id
            ?? activeNoteSummaries.first(where: { !$0.isDeleted })?.id
        selectedNoteId = replacementId
        selectedNoteIds = replacementId.map { [$0] } ?? []
        if replacementId == nil {
            syncEditorStatsFromActiveNote()
            refreshActiveNoteContext(forTargetNoteId: nil)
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
        ensureSelectedNoteMatchesNonTrashContext()
    }

    public func toggleSidebarPanel() {
        columnVisibility = .all
        withAnimation(AexusMotion.panelSpring) {
            if isFocusMode {
                exitFocusMode(restoreInspector: isNoteInspectorAvailableForCurrentView)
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
