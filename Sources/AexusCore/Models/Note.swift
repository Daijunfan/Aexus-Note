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
    public var sortOrder: Int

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
        thumbnailAttachmentId: UUID? = nil,
        sortOrder: Int = 0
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
        self.sortOrder = sortOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, folderId, title, snippet, document, plainText
        case isPinned, isLocked, isQuickNote, isDeleted, deletedAt
        case createdAt, updatedAt, tags
        case hasChecklist, hasAttachments, hasTables, hasSketches
        case hasLinks, hasMath, wordCount, characterCount, thumbnailAttachmentId
        case sortOrder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.folderId = try c.decode(UUID.self, forKey: .folderId)
        self.title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        self.snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
        self.document = try c.decodeIfPresent(NoteDocument.self, forKey: .document) ?? .empty()
        self.plainText = try c.decodeIfPresent(String.self, forKey: .plainText) ?? ""
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        self.isQuickNote = try c.decodeIfPresent(Bool.self, forKey: .isQuickNote) ?? false
        self.isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        self.deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.hasChecklist = try c.decodeIfPresent(Bool.self, forKey: .hasChecklist) ?? false
        self.hasAttachments = try c.decodeIfPresent(Bool.self, forKey: .hasAttachments) ?? false
        self.hasTables = try c.decodeIfPresent(Bool.self, forKey: .hasTables) ?? false
        self.hasSketches = try c.decodeIfPresent(Bool.self, forKey: .hasSketches) ?? false
        self.hasLinks = try c.decodeIfPresent(Bool.self, forKey: .hasLinks) ?? false
        self.hasMath = try c.decodeIfPresent(Bool.self, forKey: .hasMath) ?? false
        self.wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount) ?? 0
        self.characterCount = try c.decodeIfPresent(Int.self, forKey: .characterCount) ?? 0
        self.thumbnailAttachmentId = try c.decodeIfPresent(UUID.self, forKey: .thumbnailAttachmentId)
        self.sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}
