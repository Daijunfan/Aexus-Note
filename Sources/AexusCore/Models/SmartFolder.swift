import Foundation

/// Logical combinator for evaluating smart folder rules.
public enum SmartMatchMode: String, Codable, CaseIterable, Hashable, Sendable {
    case all
    case any
}

/// Checklist state filter for smart folder matching.
public enum ChecklistFilter: String, Codable, CaseIterable, Hashable, Sendable {
    case any
    case hasUnchecked
    case allChecked
}

/// Individual predicate evaluated against a note (and its attachments).
public enum SmartFolderRule: Codable, Hashable, Sendable {
    case tag(String)
    case createdWithinDays(Int)
    case editedWithinDays(Int)
    case checklist(ChecklistFilter)
    case hasAttachments(AttachmentKind?)
    case inFolder(UUID)
    case isPinned(Bool)
    case isLocked(Bool)
    case isQuickNote(Bool)
    case hasLinks(Bool)
    case textContains(String)
}

/// Saved dynamic filter folder matching notes by rule criteria.
public struct SmartFolder: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var matchMode: SmartMatchMode
    public var rules: [SmartFolderRule]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "gearshape.fill",
        matchMode: SmartMatchMode = .all,
        rules: [SmartFolderRule] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.matchMode = matchMode
        self.rules = rules
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
