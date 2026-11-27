import Foundation

/// User-defined task category displayed in the Files sidebar and attached to in-page checklist tasks.
public struct TaskCategory: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var colorHex: String
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "folder.badge.gearshape",
        colorHex: String = "#007AFF",
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Materialized index row for a `.checklist` paragraph inside an active, unlocked note.
public struct IndexedNoteTask: Identifiable, Hashable, Sendable {
    public var id: String {
        "\(noteId.uuidString):\(paragraphId.uuidString)"
    }

    public var noteId: UUID
    public var folderId: UUID?
    public var noteTitle: String
    public var paragraphId: UUID
    public var title: String
    public var indentLevel: Int
    public var isChecked: Bool
    public var completedAt: Date?
    public var dueDate: Date?
    public var hasTime: Bool
    public var priority: TaskPriority
    public var isFlagged: Bool
    public var categoryId: UUID?
    public var sortOrder: Int

    public init(
        noteId: UUID,
        folderId: UUID? = nil,
        noteTitle: String,
        paragraphId: UUID,
        title: String,
        indentLevel: Int = 0,
        isChecked: Bool = false,
        completedAt: Date? = nil,
        dueDate: Date? = nil,
        hasTime: Bool = false,
        priority: TaskPriority = .none,
        isFlagged: Bool = false,
        categoryId: UUID? = nil,
        sortOrder: Int = 0
    ) {
        self.noteId = noteId
        self.folderId = folderId
        self.noteTitle = noteTitle
        self.paragraphId = paragraphId
        self.title = title
        self.indentLevel = indentLevel
        self.isChecked = isChecked
        self.completedAt = completedAt
        self.dueDate = dueDate
        self.hasTime = hasTime
        self.priority = priority
        self.isFlagged = isFlagged
        self.categoryId = categoryId
        self.sortOrder = sortOrder
    }

    public func isOverdue(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isChecked, let dueDate else { return false }
        if hasTime {
            return dueDate < referenceDate
        }
        return dueDate < calendar.startOfDay(for: referenceDate)
    }
}
