import Foundation

/// Options for sorting notes in a folder or smart folder.
public enum NoteSortOption: String, Codable, CaseIterable, Hashable, Sendable {
    case manual
    case dateEdited
    case dateCreated
    case title

    public var displayName: String {
        switch self {
        case .manual: return "Manual Order"
        case .dateEdited: return "Date Edited"
        case .dateCreated: return "Date Created"
        case .title: return "Title"
        }
    }

    public func sortNotes(_ items: [Note], ascending: Bool, pinnedFirst: Bool) -> [Note] {
        items.sorted { lhs, rhs in
            if pinnedFirst && lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            switch self {
            case .manual:
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            case .dateEdited:
                return ascending ? lhs.updatedAt < rhs.updatedAt : lhs.updatedAt > rhs.updatedAt
            case .dateCreated:
                return ascending ? lhs.createdAt < rhs.createdAt : lhs.createdAt > rhs.createdAt
            case .title:
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp == .orderedSame {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
            }
        }
    }
}

/// Direction for sorting notes.
public enum SortDirection: String, Codable, CaseIterable, Hashable, Sendable {
    case ascending
    case descending

    public var displayName: String {
        switch self {
        case .ascending: return "Ascending"
        case .descending: return "Descending"
        }
    }
}
