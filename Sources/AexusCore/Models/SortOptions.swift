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
