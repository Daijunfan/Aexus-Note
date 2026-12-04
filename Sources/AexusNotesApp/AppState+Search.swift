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
    func beginGlobalSearchQuery() {
        globalSearchOwnsQuery = true
        searchTask?.cancel()
        pendingSidebarSearch = nil
    }

    func receiveGlobalSearchNotes(_ results: [SearchResult], query: String, filters: Set<SearchFilter>, folderId: UUID?) {
        let request = SidebarSearchRequest(query: query, filters: filters, folderId: folderId)
        guard globalSearchOwnsQuery, request == currentSidebarSearchRequest else { return }
        lastSidebarSearch = request
        if sidebarStore.searchResults != results { sidebarStore.searchResults = results }
    }

    func endGlobalSearchQuery() {
        globalSearchOwnsQuery = false
        let request = currentSidebarSearchRequest
        if request.query.hasPrefix(">") {
            sidebarStore.searchQuery = ""
            return
        }
        if request.isActive, request == lastSidebarSearch {
            rebuildSidebarSnapshot(isSearchActiveOverride: true, searchResultsOverride: sidebarStore.searchResults)
            if sidebarStore.viewMode == .gallery || sidebarStore.isSplitNotesListVisible { objectWillChange.send() }
        } else {
            runSearchIfNeeded(forceRefresh: false)
        }
    }

    func globalSearchNoteDrafts() -> [UUID: Note] {
        var drafts: [UUID: Note] = [:]
        for id in liveDraftMetadata.keys { drafts[id] = note(for: id) }
        return drafts
    }

    private var currentSidebarSearchRequest: SidebarSearchRequest {
        makeSidebarSearchRequest(
            query: sidebarStore.searchQuery, filters: sidebarStore.activeSearchFilters,
            inFolderOnly: sidebarStore.searchInCurrentFolderOnly, destination: sidebarStore.selectedDestination
        )
    }

    private func makeSidebarSearchRequest(
        query: String, filters: Set<SearchFilter>, inFolderOnly: Bool, destination: SidebarDestination
    ) -> SidebarSearchRequest {
        let folderId: UUID?
        if inFolderOnly, case .folder(let id) = destination {
            folderId = id
        } else {
            folderId = nil
        }
        return SidebarSearchRequest(query: query.trimmingCharacters(in: .whitespacesAndNewlines), filters: filters, folderId: folderId)
    }

    func runSearchIfNeeded(
        query explicitQuery: String? = nil,
        filters explicitFilters: Set<SearchFilter>? = nil,
        inFolderOnly explicitInFolderOnly: Bool? = nil,
        destination explicitDestination: SidebarDestination? = nil,
        forceRefresh: Bool = true
    ) {
        guard !globalSearchOwnsQuery, !sidebarStore.isGlobalSearchPresented else { return }
        let request = makeSidebarSearchRequest(
            query: explicitQuery ?? sidebarStore.searchQuery,
            filters: explicitFilters ?? sidebarStore.activeSearchFilters,
            inFolderOnly: explicitInFolderOnly ?? sidebarStore.searchInCurrentFolderOnly,
            destination: explicitDestination ?? sidebarStore.selectedDestination
        )
        guard request == currentSidebarSearchRequest,
              forceRefresh || (request != lastSidebarSearch && request != pendingSidebarSearch) else { return }
        searchTask?.cancel()
        pendingSidebarSearch = nil
        let wasActive = sidebarStore.isSearchActive
        if wasActive != request.isActive { sidebarStore.isSearchActive = request.isActive }
        guard request.isActive, let engine = searchEngine else {
            lastSidebarSearch = nil
            if wasActive || !sidebarStore.searchResults.isEmpty {
                if !sidebarStore.searchResults.isEmpty { sidebarStore.searchResults = [] }
                rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
            }
            return
        }

        pendingSidebarSearch = request
        searchTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                (try? engine.search(query: request.query, filters: request.filters, folderId: request.folderId)) ?? []
            }
            let results = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard !Task.isCancelled, let self else { return }
            if self.pendingSidebarSearch == request { self.pendingSidebarSearch = nil }
            guard !self.globalSearchOwnsQuery, !self.sidebarStore.isGlobalSearchPresented,
                  request == self.currentSidebarSearchRequest else { return }
            self.lastSidebarSearch = request
            if self.sidebarStore.searchResults != results { self.sidebarStore.searchResults = results }
            self.rebuildSidebarSnapshot(isSearchActiveOverride: true, searchResultsOverride: results)
            if self.sidebarStore.viewMode == .gallery || self.sidebarStore.isSplitNotesListVisible {
                self.objectWillChange.send()
            }
        }
    }

    // MARK: - Search, View Chrome & Focus Mode

    public func focusSearch(allNotesScope: Bool = false) {
        presentGlobalSearch(allNotesScope: allNotesScope)
    }

    public func clearSearch() {
        searchTask?.cancel()
        lastSidebarSearch = nil
        pendingSidebarSearch = nil
        searchQuery = ""
        activeSearchFilters.removeAll()
        searchResults = []
        sidebarStore.isSearchActive = false
        if !isBatchingSidebarUpdates {
            rebuildSidebarSnapshot(isSearchActiveOverride: false, searchResultsOverride: [])
        }
    }

    public func toggleSearchFilter(_ filter: SearchFilter) {
        if activeSearchFilters.contains(filter) {
            activeSearchFilters.remove(filter)
        } else {
            activeSearchFilters.insert(filter)
        }
    }

}
