import Combine
import Foundation
import AexusCore

/// Fields owned by the existing debounced document-metadata calculation.
struct NoteCatalogDraftPatch: Equatable, Sendable {
    let title: String
    let snippet: String
    let tags: [String]
    let hasChecklist: Bool
    let hasAttachments: Bool
    let hasTables: Bool
    let hasSketches: Bool
    let hasLinks: Bool
    let hasMath: Bool
    let wordCount: Int
    let characterCount: Int
    let thumbnailAttachmentId: UUID?
    let updatedAt: Date

    func applying(to stored: AexusCore.NoteSummary) -> AexusCore.NoteSummary {
        AexusCore.NoteSummary(
            id: stored.id,
            folderId: stored.folderId,
            title: title,
            snippet: snippet,
            isPinned: stored.isPinned,
            isLocked: stored.isLocked,
            isQuickNote: stored.isQuickNote,
            isDeleted: stored.isDeleted,
            deletedAt: stored.deletedAt,
            createdAt: stored.createdAt,
            updatedAt: updatedAt,
            tags: tags,
            hasChecklist: hasChecklist,
            hasAttachments: hasAttachments,
            hasTables: hasTables,
            hasSketches: hasSketches,
            hasLinks: hasLinks,
            hasMath: hasMath,
            wordCount: wordCount,
            characterCount: characterCount,
            thumbnailAttachmentId: stored.thumbnailAttachmentId ?? thumbnailAttachmentId,
            sortOrder: stored.sortOrder
        )
    }
}

/// Readable picker/search metadata; it is neither a Note nor a persisted summary.
struct ReadableNoteMetadata: Identifiable, Hashable, Sendable {
    let id: UUID
    let folderId: UUID
    let title: String
    let snippet: String
    let tags: [String]
    let isLocked: Bool
    let isDeleted: Bool
    let updatedAt: Date
}

@MainActor
final class NoteCatalogStore: ObservableObject {
    enum Lookup: Equatable, Sendable {
        case notLoaded
        case present(AexusCore.NoteSummary)
        case absentFromSnapshot
    }

    enum CommitUpdate {
        case unchanged
        case updated
        case requiresReload
    }

    private enum Position: Equatable {
        case active(Int)
        case recentlyDeleted(Int)
    }

    private struct Catalog: Equatable {
        var active: [AexusCore.NoteSummary]
        var recentlyDeleted: [AexusCore.NoteSummary]
        var byId: [UUID: AexusCore.NoteSummary]
        let positions: [UUID: Position]
        let duplicateIds: Set<UUID>
        let hasLoaded: Bool

        init(
            active: [AexusCore.NoteSummary] = [],
            recentlyDeleted: [AexusCore.NoteSummary] = [],
            hasLoaded: Bool = false
        ) {
            self.active = active
            self.recentlyDeleted = recentlyDeleted
            self.hasLoaded = hasLoaded
            var byId: [UUID: AexusCore.NoteSummary] = [:]
            var positions: [UUID: Position] = [:]
            var duplicates: Set<UUID> = []
            byId.reserveCapacity(active.count + recentlyDeleted.count)
            positions.reserveCapacity(active.count + recentlyDeleted.count)
            for (index, summary) in active.enumerated() {
                if byId.updateValue(summary, forKey: summary.id) != nil {
                    duplicates.insert(summary.id)
                }
                positions[summary.id] = .active(index)
            }
            for (index, summary) in recentlyDeleted.enumerated() {
                if byId.updateValue(summary, forKey: summary.id) != nil {
                    duplicates.insert(summary.id)
                }
                positions[summary.id] = .recentlyDeleted(index)
            }
            self.byId = byId
            self.positions = positions
            duplicateIds = duplicates
        }
    }

    private struct SessionContent: Equatable {
        let title: String
        let snippet: String
        let tags: [String]
        let updatedAt: Date
    }

    private struct Snapshot: Equatable {
        var catalog = Catalog()
        var drafts: [UUID: NoteCatalogDraftPatch] = [:]
        var sessionContent: [UUID: SessionContent] = [:]
    }

    @Published private var snapshot = Snapshot()
    @Published private(set) var contentRevision = UUID()

    var hasLoaded: Bool { snapshot.catalog.hasLoaded }
    var activeSummaries: [AexusCore.NoteSummary] { snapshot.catalog.active }
    var recentlyDeletedSummaries: [AexusCore.NoteSummary] { snapshot.catalog.recentlyDeleted }
    var summariesById: [UUID: AexusCore.NoteSummary] { snapshot.catalog.byId }

    /// Sidebar's current active-note overlay policy; locked snippets/tags remain redacted.
    var activeListSummaries: [AexusCore.NoteSummary] {
        guard !snapshot.drafts.isEmpty else { return snapshot.catalog.active }
        return snapshot.catalog.active.map { stored in
            snapshot.drafts[stored.id]?.applying(to: stored) ?? stored
        }
    }

    /// Preserves source ordering and duplicate positions without retaining any body.
    var readableActiveMetadata: [ReadableNoteMetadata] {
        snapshot.catalog.active.compactMap { stored in
            guard !stored.isDeleted else { return nil }
            return readableMetadata(for: stored.id)
        }
    }

    init() {}

    /// Wakes body consumers after a complete load, commit, or reload; freshness uses owner generations.
    func publishContentRevision() {
        contentRevision = UUID()
    }

    /// Call only with complete, successfully read persisted metadata collections.
    @discardableResult
    func replacePersisted(
        active: [AexusCore.NoteSummary],
        recentlyDeleted: [AexusCore.NoteSummary]
    ) -> Bool {
        guard !snapshot.catalog.hasLoaded
            || snapshot.catalog.active != active
            || snapshot.catalog.recentlyDeleted != recentlyDeleted else { return false }
        var next = snapshot
        next.catalog = Catalog(active: active, recentlyDeleted: recentlyDeleted, hasLoaded: true)
        // Missing catalog entries do not authorize discarding caller-owned drafts.
        snapshot = next
        return true
    }

    /// Tests whether an existing row can be updated without changing catalog membership.
    func canUpdateCommittedMetadata(_ summary: AexusCore.NoteSummary) -> Bool {
        guard snapshot.catalog.hasLoaded,
              !snapshot.catalog.duplicateIds.contains(summary.id),
              snapshot.catalog.positions[summary.id] != nil,
              let previous = snapshot.catalog.byId[summary.id] else { return false }
        return previous.isDeleted == summary.isDeleted
    }

    /// Existing-item metadata commits preserve order; membership changes require a fresh catalog.
    @discardableResult
    func updateCommittedMetadata(_ summary: AexusCore.NoteSummary) -> CommitUpdate {
        guard canUpdateCommittedMetadata(summary),
              let position = snapshot.catalog.positions[summary.id],
              let previous = snapshot.catalog.byId[summary.id] else { return .requiresReload }
        guard previous != summary else { return .unchanged }

        var next = snapshot
        switch position {
        case .active(let index):
            next.catalog.active[index] = summary
        case .recentlyDeleted(let index):
            next.catalog.recentlyDeleted[index] = summary
        }
        next.catalog.byId[summary.id] = summary
        snapshot = next
        return .updated
    }

    func lookup(for id: UUID) -> Lookup {
        if let summary = snapshot.catalog.byId[id] { return .present(summary) }
        return hasLoaded ? .absentFromSnapshot : .notLoaded
    }

    /// A nil result is a metadata-cache miss, not proof of database absence.
    func summary(for id: UUID) -> AexusCore.NoteSummary? {
        snapshot.catalog.byId[id]
    }

    func listSummary(for id: UUID) -> AexusCore.NoteSummary? {
        guard let stored = summary(for: id) else { return nil }
        return snapshot.drafts[id]?.applying(to: stored) ?? stored
    }

    /// Matches the title precedence of an already-readable note without loading its body.
    func liveTitle(for id: UUID) -> String? {
        guard let stored = summary(for: id) else { return nil }
        let session = stored.isLocked ? snapshot.sessionContent[id] : nil
        return snapshot.drafts[id]?.title ?? session?.title ?? stored.title
    }

    func draftMetadata(for id: UUID) -> NoteCatalogDraftPatch? {
        snapshot.drafts[id]
    }

    /// Replaces the complete owned draft projection, including explicitly removed entries.
    func replaceDraftMetadata(_ patches: [UUID: NoteCatalogDraftPatch]) {
        guard snapshot.drafts != patches else { return }
        var next = snapshot
        next.drafts = patches
        snapshot = next
    }

    /// Publish at the existing metadata cadence; nil is only for an explicit matching clear.
    func setDraftMetadata(_ patch: NoteCatalogDraftPatch?, for id: UUID) {
        guard snapshot.drafts[id] != patch else { return }
        var next = snapshot
        next.drafts[id] = patch
        snapshot = next
    }

    /// The caller supplies a real successfully unlocked Note; no document is retained.
    func setSessionReadableMetadata(from note: Note) {
        guard note.isLocked else {
            clearSessionReadableMetadata(for: note.id)
            return
        }
        let content = SessionContent(
            title: note.title,
            snippet: note.snippet,
            tags: note.tags,
            updatedAt: note.updatedAt
        )
        guard snapshot.sessionContent[note.id] != content else { return }
        var next = snapshot
        next.sessionContent[note.id] = content
        snapshot = next
    }

    func clearSessionReadableMetadata(for id: UUID) {
        guard snapshot.sessionContent[id] != nil else { return }
        var next = snapshot
        next.sessionContent.removeValue(forKey: id)
        snapshot = next
    }

    func clearSessionReadableMetadata() {
        guard !snapshot.sessionContent.isEmpty else { return }
        var next = snapshot
        next.sessionContent.removeAll()
        snapshot = next
    }

    func readableMetadata(for id: UUID) -> ReadableNoteMetadata? {
        guard let stored = summary(for: id) else { return nil }
        let session = stored.isLocked ? snapshot.sessionContent[id] : nil
        guard !stored.isLocked || session != nil else { return nil }
        let draft = snapshot.drafts[id]
        return ReadableNoteMetadata(
            id: stored.id,
            folderId: stored.folderId,
            title: draft?.title ?? session?.title ?? stored.title,
            snippet: draft?.snippet ?? session?.snippet ?? stored.snippet,
            tags: draft?.tags ?? session?.tags ?? stored.tags,
            isLocked: stored.isLocked,
            isDeleted: stored.isDeleted,
            updatedAt: draft?.updatedAt ?? session?.updatedAt ?? stored.updatedAt
        )
    }

    /// Use only after a successful permanent deletion or an explicit successful absence read.
    @discardableResult
    func removeAfterConfirmedDeletion(noteId: UUID) -> Bool {
        var next = snapshot
        next.catalog = Catalog(
            active: snapshot.catalog.active.filter { $0.id != noteId },
            recentlyDeleted: snapshot.catalog.recentlyDeleted.filter { $0.id != noteId },
            hasLoaded: snapshot.catalog.hasLoaded
        )
        next.drafts.removeValue(forKey: noteId)
        next.sessionContent.removeValue(forKey: noteId)
        guard next != snapshot else { return false }
        snapshot = next
        return true
    }
}
