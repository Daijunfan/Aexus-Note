import Foundation

/// Primary Note entity stored in SQLite and indexed in FTS5 (when unlocked).
public struct Note: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var folderId: UUID
    public var title: String
    public var snippet: String
    public var document: NoteDocument
    public var plainText: String
    public var isPinned: Bool
    public var isLocked: Bool
    public var isQuickNote: Bool
    public var isDeleted: Bool
    public var deletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var tags: [String]
    public var hasChecklist: Bool
    public var hasAttachments: Bool
    public var hasTables: Bool
    public var hasSketches: Bool
    public var hasLinks: Bool
    public var hasMath: Bool
    public var wordCount: Int
    public var characterCount: Int
    public var thumbnailAttachmentId: UUID?

    public init(
        id: UUID = UUID(),
        folderId: UUID,
        title: String = "",
        snippet: String = "",
        document: NoteDocument = .empty(),
        plainText: String = "",
        isPinned: Bool = false,
        isLocked: Bool = false,
        isQuickNote: Bool = false,
        isDeleted: Bool = false,
        deletedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        tags: [String] = [],
        hasChecklist: Bool = false,
        hasAttachments: Bool = false,
        hasTables: Bool = false,
        hasSketches: Bool = false,
        hasLinks: Bool = false,
        hasMath: Bool = false,
        wordCount: Int = 0,
        characterCount: Int = 0,
        thumbnailAttachmentId: UUID? = nil
    ) {
        self.id = id
        self.folderId = folderId
        self.title = title
        self.snippet = snippet
        self.document = document
        self.plainText = plainText
        self.isPinned = isPinned
        self.isLocked = isLocked
        self.isQuickNote = isQuickNote
        self.isDeleted = isDeleted
        self.deletedAt = deletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.tags = tags
        self.hasChecklist = hasChecklist
        self.hasAttachments = hasAttachments
        self.hasTables = hasTables
        self.hasSketches = hasSketches
        self.hasLinks = hasLinks
        self.hasMath = hasMath
        self.wordCount = wordCount
        self.characterCount = characterCount
        self.thumbnailAttachmentId = thumbnailAttachmentId
    }
}
