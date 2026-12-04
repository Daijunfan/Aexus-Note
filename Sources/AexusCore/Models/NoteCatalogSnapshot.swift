import Foundation

/// Exact persisted row selected by the catalog's legacy UUID lookup order.
public struct NoteRowReference: Hashable, Sendable {
    public let noteID: UUID
    internal let rawID: String

    /// The editor's existing UUID write endpoint addresses only this key spelling.
    public var isCanonicalUUIDKey: Bool { rawID == noteID.uuidString }

    internal init(rawID: String, noteID: UUID) {
        self.rawID = rawID
        self.noteID = noteID
    }
}

/// Metadata and UI body references captured from one read transaction.
public struct NoteCatalogSnapshot: Sendable {
    public let smartFolders: SmartFolderCatalogSnapshot
    public let recentlyDeletedSummaries: [NoteSummary]
    public let referencesByID: [UUID: NoteRowReference]

    internal init(
        smartFolders: SmartFolderCatalogSnapshot,
        recentlyDeletedSummaries: [NoteSummary],
        referencesByID: [UUID: NoteRowReference]
    ) {
        self.smartFolders = smartFolders
        self.recentlyDeletedSummaries = recentlyDeletedSummaries
        self.referencesByID = referencesByID
    }
}
