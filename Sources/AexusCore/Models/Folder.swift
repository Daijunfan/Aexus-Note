import Foundation

/// Represents a user-created or system folder containing notes and optional subfolders.
public struct Folder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var parentId: UUID?
    public var icon: String
    public var colorHex: String?
    public var sortOrder: Int
    public var sortPreference: NoteSortOption?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        parentId: UUID? = nil,
        icon: String = "folder",
        colorHex: String? = nil,
        sortOrder: Int = 0,
        sortPreference: NoteSortOption? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.sortPreference = sortPreference
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
