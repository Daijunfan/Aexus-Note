import Foundation

/// Immutable list metadata. Hydrate a Note before editing, exporting, or saving.
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let folderId: UUID
    public let title: String
    public let snippet: String
    public let isPinned: Bool
    public let isLocked: Bool
    public let isQuickNote: Bool
    public let isDeleted: Bool
    public let deletedAt: Date?
    public let createdAt: Date
    public let updatedAt: Date
    public let tags: [String]
    public let hasChecklist: Bool
    public let hasAttachments: Bool
    public let hasTables: Bool
    public let hasSketches: Bool
    public let hasLinks: Bool
    public let hasMath: Bool
    public let wordCount: Int
    public let characterCount: Int
    public let thumbnailAttachmentId: UUID?
    public let sortOrder: Int

    public init(
        id: UUID,
        folderId: UUID,
        title: String,
        snippet: String,
        isPinned: Bool,
        isLocked: Bool,
        isQuickNote: Bool,
        isDeleted: Bool,
        deletedAt: Date?,
        createdAt: Date,
        updatedAt: Date,
        tags: [String],
        hasChecklist: Bool,
        hasAttachments: Bool,
        hasTables: Bool,
        hasSketches: Bool,
        hasLinks: Bool,
        hasMath: Bool,
        wordCount: Int,
        characterCount: Int,
        thumbnailAttachmentId: UUID?,
        sortOrder: Int
    ) {
        self.id = id
        self.folderId = folderId
        self.title = title
        self.snippet = isLocked ? "" : snippet
        self.isPinned = isPinned
        self.isLocked = isLocked
        self.isQuickNote = isQuickNote
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tags = isLocked ? [] : tags
        self.hasChecklist = hasChecklist
        self.hasAttachments = hasAttachments
        self.hasTables = hasTables
        self.hasSketches = hasSketches
        self.hasLinks = hasLinks
        self.hasMath = hasMath
        self.wordCount = wordCount
        self.characterCount = characterCount
        self.thumbnailAttachmentId = thumbnailAttachmentId
        self.sortOrder = sortOrder
    }

    /// Projects an already-loaded or newly committed note without another query.
    public init(_ note: Note) {
        self.init(
            id: note.id,
            folderId: note.folderId,
            title: note.title,
            snippet: note.snippet,
            isPinned: note.isPinned,
            isLocked: note.isLocked,
            isQuickNote: note.isQuickNote,
            isDeleted: note.isDeleted,
            deletedAt: note.deletedAt,
            createdAt: note.createdAt,
            updatedAt: note.updatedAt,
            tags: note.tags,
            hasChecklist: note.hasChecklist,
            hasAttachments: note.hasAttachments,
            hasTables: note.hasTables,
            hasSketches: note.hasSketches,
            hasLinks: note.hasLinks,
            hasMath: note.hasMath,
            wordCount: note.wordCount,
            characterCount: note.characterCount,
            thumbnailAttachmentId: note.thumbnailAttachmentId,
            sortOrder: note.sortOrder
        )
    }
}
