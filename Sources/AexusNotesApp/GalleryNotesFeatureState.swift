import Foundation
import SwiftUI
import Combine
import AexusCore

private struct GalleryRawNotes: Sendable {
    let active: [Note]
    let recentlyDeleted: [Note]
}

/// Gallery previews use displayed raw positions, not the global UUID reference winner.
@MainActor
final class GalleryNotesFeatureState: ObservableObject {
    @Published private(set) var previewNotesById: [UUID: Note]?

    private struct Source: Equatable {
        let storeEpoch: UUID
        let catalogEpoch: UUID
        let generations: [UUID: UUID]
        let references: [UUID: NoteRowReference]
        let contentRevision: UUID
        let activeSummaries: [AexusCore.NoteSummary]
        let recentlyDeletedSummaries: [AexusCore.NoteSummary]
    }

    private struct Request: Equatable {
        let source: Source
        let projectionFrame: NoteCatalogProjectionFrame
        let matchingIndicesByFolder: [UUID: [Int]]
        let referenceDate: Date
        let mutationGeneration: UUID
        let draftIdentities: [UUID: EditorDraftIdentity]
        let draftMetadata: [UUID: AppState.LiveDraftMetadata]
        let unlockedIDs: Set<UUID>
        let folders: [Folder]
        let smartFolders: [SmartFolder]
        let attachments: [Attachment]
        let links: [NoteLink]
        let tagCounts: [TagCountItem]
        let taskCategories: [TaskCategory]
        let indexedTasks: [IndexedNoteTask]
        let destination: SidebarDestination
        let selectedTags: Set<String>
        let searchQuery: String
        let searchFilters: Set<SearchFilter>
        let searchInCurrentFolderOnly: Bool
        let isSearchActive: Bool
        let searchResults: [SearchResult]
        let defaultSort: NoteSortOption
        let sortDirection: SortDirection
        let accentHex: String
        let defaultFolderId: UUID?
        let displayedRows: [NoteRowModel]
        let locale: String
    }

    private var rawNotes: GalleryRawNotes?
    private var rawSource: Source?
    private var completedRequest: Request?
    private var reloadRequestedForSource: Source?
    private var requestToken = UUID()
    private var worker: Task<GalleryRawNotes, Error>?

    private func request(from appState: AppState) -> Request? {
        guard appState.noteCatalogStore.hasLoaded,
              !appState.noteCatalogRuntime.deferredFullReload,
              let projection = appState.noteCatalogProjectionState,
              projection.frame.storeEpoch == appState.pendingDocumentSaves.storeEpoch,
              projection.frame.smartFolders == appState.smartFolders,
              projection.frame.attachments == appState.allAttachments,
              projection.snapshot.persistedSummaries == appState.activeNoteSummaries,
              projection.snapshot.summaries.count == appState.activeNoteSummaries.count else {
            return nil
        }
        for folder in appState.smartFolders {
            guard let indices = projection.snapshot.matchingIndicesByFolder[folder.id],
                  indices.allSatisfy({ projection.snapshot.persistedSummaries.indices.contains($0) }) else {
                return nil
            }
        }
        var identities = appState.nativePersistence.liveIdentities
        for (id, identity) in appState.pendingDocumentSaves.pendingState.latestIdentities {
            identities[id] = identity
        }
        let sidebar = appState.sidebarStore
        return Request(
            source: Source(
                storeEpoch: appState.pendingDocumentSaves.storeEpoch,
                catalogEpoch: appState.noteCatalogMutationEpoch,
                generations: appState.noteCatalogMutationGenerations,
                references: appState.noteCatalogRuntime.referencesByID,
                contentRevision: appState.noteCatalogStore.contentRevision,
                activeSummaries: appState.activeNoteSummaries,
                recentlyDeletedSummaries: appState.recentlyDeletedNoteSummaries
            ),
            projectionFrame: projection.frame,
            matchingIndicesByFolder: projection.snapshot.matchingIndicesByFolder,
            referenceDate: projection.referenceDate,
            mutationGeneration: appState.nativePersistence.followupGeneration,
            draftIdentities: identities,
            draftMetadata: appState.liveDraftMetadata,
            unlockedIDs: Set(appState.unlockedNoteCache.keys),
            folders: appState.folders,
            smartFolders: appState.smartFolders,
            attachments: appState.allAttachments,
            links: appState.allLinks,
            tagCounts: appState.tagCounts.map { TagCountItem(tag: $0.tag, count: $0.count) },
            taskCategories: appState.taskCategories,
            indexedTasks: appState.indexedTasks,
            destination: sidebar.selectedDestination,
            selectedTags: sidebar.selectedTags,
            searchQuery: sidebar.searchQuery,
            searchFilters: sidebar.activeSearchFilters,
            searchInCurrentFolderOnly: sidebar.searchInCurrentFolderOnly,
            isSearchActive: sidebar.isSearchActive,
            searchResults: sidebar.searchResults,
            defaultSort: appState.settings.defaultSort,
            sortDirection: appState.settings.sortDirection,
            accentHex: appState.settings.accentColorHex,
            defaultFolderId: appState.defaultFolderId,
            displayedRows: sidebar.snapshot.displayedNotes,
            locale: "\(Locale.current.identifier)|\(L10n.effectiveLanguageCode)"
        )
    }

    func prepare(using appState: AppState) async throws {
        guard let captured = request(from: appState) else {
            invalidatePendingResult()
            return
        }
        if captured == completedRequest { return }
        invalidatePendingResult()
        let token = requestToken
        let draftDocuments = appState.liveDraftDocuments
        let loaded: GalleryRawNotes

        if rawSource == captured.source, let rawNotes {
            loaded = rawNotes
        } else {
            let repository = try appState.requireRepository()
            let read = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try repository.database.readTransaction { _ in
                    let active = try repository.fetchAllNotes()
                    try Task.checkCancellation()
                    let recentlyDeleted = try repository.fetchRecentlyDeletedNotes()
                    try Task.checkCancellation()
                    return GalleryRawNotes(active: active, recentlyDeleted: recentlyDeleted)
                }
            }
            worker = read
            defer {
                if requestToken == token { worker = nil }
            }
            loaded = try await withTaskCancellationHandler {
                try await read.value
            } onCancel: {
                read.cancel()
            }
        }

        try Task.checkCancellation()
        guard requestToken == token, captured == request(from: appState) else {
            throw CancellationError()
        }
        if rawSource != captured.source {
            guard loaded.active.map({ AexusCore.NoteSummary($0) }) == captured.source.activeSummaries,
                  loaded.recentlyDeleted.map({ AexusCore.NoteSummary($0) })
                    == captured.source.recentlyDeletedSummaries else {
                rawNotes = nil
                rawSource = nil
                if reloadRequestedForSource != captured.source {
                    reloadRequestedForSource = captured.source
                    appState.requestNoteCatalogReload(recoverCommittedOverlays: false)
                }
                throw CancellationError()
            }
            rawNotes = loaded
            rawSource = captured.source
            reloadRequestedForSource = nil
        }

        // Durable private overlays may outlive a receipt; display metadata follows the published frame.
        let active = loaded.active.map { note in
            Self.applyingDraft(
                to: note,
                document: draftDocuments[note.id],
                metadata: captured.projectionFrame.draftPatches[note.id],
                liveMetadata: captured.draftMetadata[note.id],
                unlockedIDs: captured.unlockedIDs
            )
        }
        var stableRuleMatches: [UUID: [Note]] = [:]
        for folder in captured.smartFolders {
            guard let indices = captured.matchingIndicesByFolder[folder.id] else {
                throw CancellationError()
            }
            // These positions were evaluated with the captured projection's referenceDate.
            // Supplying every folder also prevents a fresh relative-time evaluation here.
            stableRuleMatches[folder.id] = indices.map { active[$0] }
        }
        let snapshot = SidebarStore.buildSnapshot(
            folders: captured.folders,
            notes: active,
            recentlyDeletedNotes: loaded.recentlyDeleted,
            smartFolders: captured.smartFolders,
            allAttachments: captured.attachments,
            allLinks: captured.links,
            tagCounts: captured.tagCounts.map { (tag: $0.tag, count: $0.count) },
            taskCategories: captured.taskCategories,
            indexedTasks: captured.indexedTasks,
            unlockedNoteIds: captured.unlockedIDs,
            selectedDestination: captured.destination,
            selectedTags: captured.selectedTags,
            isSearchActive: captured.isSearchActive,
            searchResults: captured.searchResults,
            defaultSort: captured.defaultSort,
            sortDirection: captured.sortDirection,
            accentHex: captured.accentHex,
            defaultFolderId: captured.defaultFolderId,
            stableRuleMatches: stableRuleMatches,
            includeGraphMetrics: false
        )
        guard snapshot.displayedFullNotesAreComplete,
              Self.sameRowSources(snapshot.displayedNotes, captured.displayedRows) else {
            // The metadata owner may still be publishing a newer complete rule frame.
            throw CancellationError()
        }
        var previews: [UUID: Note] = [:]
        for note in snapshot.displayedFullNotes where !note.isLocked {
            // A later locked duplicate must not erase an earlier unlocked preview.
            previews[note.id] = note
        }
        completedRequest = captured
        previewNotesById = previews
    }

    private static func applyingDraft(
        to note: Note,
        document: NoteDocument?,
        metadata: NoteCatalogDraftPatch?,
        liveMetadata: AppState.LiveDraftMetadata?,
        unlockedIDs: Set<UUID>
    ) -> Note {
        guard document != nil || metadata != nil else { return note }
        var copy = note
        if let document, !copy.isLocked || unlockedIDs.contains(copy.id) {
            copy.document = document
        }
        if let metadata {
            copy.title = metadata.title
            copy.snippet = copy.isLocked ? "" : metadata.snippet
            if copy.isLocked {
                copy.plainText = ""
            } else if let liveMetadata, catalogPatch(from: liveMetadata) == metadata {
                copy.plainText = liveMetadata.plainText
            }
            copy.tags = copy.isLocked ? [] : metadata.tags
            copy.hasChecklist = metadata.hasChecklist
            copy.hasAttachments = metadata.hasAttachments
            copy.hasTables = metadata.hasTables
            copy.hasSketches = metadata.hasSketches
            copy.hasLinks = metadata.hasLinks
            copy.hasMath = metadata.hasMath
            copy.wordCount = metadata.wordCount
            copy.characterCount = metadata.characterCount
            if copy.thumbnailAttachmentId == nil {
                copy.thumbnailAttachmentId = metadata.thumbnailAttachmentId
            }
            copy.updatedAt = metadata.updatedAt
        }
        return copy
    }

    private static func catalogPatch(from metadata: AppState.LiveDraftMetadata) -> NoteCatalogDraftPatch {
        NoteCatalogDraftPatch(
            title: metadata.title, snippet: metadata.snippet, tags: metadata.tags,
            hasChecklist: metadata.hasChecklist, hasAttachments: metadata.hasAttachments,
            hasTables: metadata.hasTables, hasSketches: metadata.hasSketches,
            hasLinks: metadata.hasLinks, hasMath: metadata.hasMath,
            wordCount: metadata.wordCount, characterCount: metadata.characterCount,
            thumbnailAttachmentId: metadata.thumbnailAttachmentId, updatedAt: metadata.updatedAt
        )
    }

    private static func sameRowSources(_ lhs: [NoteRowModel], _ rhs: [NoteRowModel]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            // A midnight date-label change does not change the row's body source.
            left.id == right.id && left.folderId == right.folderId
                && left.title == right.title && left.snippet == right.snippet
                && left.updatedAt == right.updatedAt && left.createdAt == right.createdAt
                && left.isPinned == right.isPinned && left.isLocked == right.isLocked
                && left.isRedactedLocked == right.isRedactedLocked && left.isQuickNote == right.isQuickNote
                && left.isDeleted == right.isDeleted && left.deletedAt == right.deletedAt
                && left.hasChecklist == right.hasChecklist && left.hasTables == right.hasTables
                && left.hasSketches == right.hasSketches && left.hasAttachments == right.hasAttachments
                && left.hasAudio == right.hasAudio && left.thumbnailAttachmentId == right.thumbnailAttachmentId
                && left.folderName == right.folderName && left.folderColorHex == right.folderColorHex
                && left.tags == right.tags && left.hasLinks == right.hasLinks
                && left.hasMath == right.hasMath && left.sortOrder == right.sortOrder
        }
    }

    private func invalidatePendingResult() {
        requestToken = UUID()
        worker?.cancel()
        worker = nil
        completedRequest = nil
        if previewNotesById != nil { previewNotesById = nil }
    }

    func release() {
        invalidatePendingResult()
        rawNotes = nil
        rawSource = nil
        reloadRequestedForSource = nil
    }
}

/// Metadata cards remain mounted while their exact preview source is being prepared.
@MainActor
struct PreparedGalleryNotesFeatureView<Content: View>: View {
    let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @StateObject private var featureState = GalleryNotesFeatureState()
    @State private var requestID = UUID()
    private let content: ([UUID: Note]?) -> Content

    init(appState: AppState, @ViewBuilder content: @escaping ([UUID: Note]?) -> Content) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.content = content
    }

    var body: some View {
        content(featureState.previewNotesById)
            .task(id: requestID) {
                do {
                    try await featureState.prepare(using: appState)
                } catch is CancellationError {
                    // A newer source or an incomplete metadata frame owns the next attempt.
                } catch {
                    guard !Task.isCancelled else { return }
                    appState.showToast(
                        error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true
                    )
                }
            }
            .onReceive(sidebarStore.objectWillChange) { _ in requestID = UUID() }
            .onReceive(noteCatalogStore.objectWillChange) { _ in requestID = UUID() }
            .onDisappear { featureState.release() }
    }
}
