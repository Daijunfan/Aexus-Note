import Foundation
import CoreGraphics

/// Directed link edge between two notes for backlinks and the knowledge graph.
public struct NoteLink: Codable, Hashable, Identifiable, Sendable {
    public var sourceNoteId: UUID
    public var targetNoteId: UUID
    public var targetTitle: String
    public var contextSnippet: String

    public var id: String {
        "\(sourceNoteId.uuidString)->\(targetNoteId.uuidString)"
    }

    public init(
        sourceNoteId: UUID,
        targetNoteId: UUID,
        targetTitle: String,
        contextSnippet: String = ""
    ) {
        self.sourceNoteId = sourceNoteId
        self.targetNoteId = targetNoteId
        self.targetTitle = targetTitle
        self.contextSnippet = contextSnippet
    }
}

/// Immutable point-in-time snapshot of a note for version history and restore.
public struct NoteVersion: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var noteId: UUID
    public var title: String
    public var documentJSON: Data
    public var plainText: String
    public var reason: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        noteId: UUID,
        title: String,
        documentJSON: Data,
        plainText: String,
        reason: String = "Snapshot",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.noteId = noteId
        self.title = title
        self.documentJSON = documentJSON
        self.plainText = plainText
        self.reason = reason
        self.createdAt = createdAt
    }
}

/// Reusable structured note template.
public struct NoteTemplate: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var description: String
    public var document: NoteDocument
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "doc.text",
        description: String = "",
        document: NoteDocument,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.document = document
        self.isBuiltIn = isBuiltIn
    }
}

/// Application color scheme override.
public enum AppAppearance: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Global user preferences persisted in SQLite metadata.
public struct AppSettings: Codable, Hashable, Sendable {
    public var appearance: AppAppearance
    public var accentColorHex: String
    public var defaultSort: NoteSortOption
    public var sortDirection: SortDirection
    public var groupByDate: Bool
    public var newNoteStartsWith: ParagraphStyle
    public var defaultFontSize: CGFloat
    public var sortCheckedItemsToBottom: Bool
    public var enableMarkdownShortcuts: Bool
    public var enableMathNotes: Bool
    public var showWordCountBar: Bool
    public var useBiometricsForLockedNotes: Bool
    public var autoLockMinutes: Int

    public init(
        appearance: AppAppearance = .system,
        accentColorHex: String = "#E5A900",
        defaultSort: NoteSortOption = .dateEdited,
        sortDirection: SortDirection = .descending,
        groupByDate: Bool = true,
        newNoteStartsWith: ParagraphStyle = .title,
        defaultFontSize: CGFloat = 15,
        sortCheckedItemsToBottom: Bool = false,
        enableMarkdownShortcuts: Bool = true,
        enableMathNotes: Bool = true,
        showWordCountBar: Bool = true,
        useBiometricsForLockedNotes: Bool = true,
        autoLockMinutes: Int = 5
    ) {
        self.appearance = appearance
        self.accentColorHex = accentColorHex
        self.defaultSort = defaultSort
        self.sortDirection = sortDirection
        self.groupByDate = groupByDate
        self.newNoteStartsWith = newNoteStartsWith
        self.defaultFontSize = defaultFontSize
        self.sortCheckedItemsToBottom = sortCheckedItemsToBottom
        self.enableMarkdownShortcuts = enableMarkdownShortcuts
        self.enableMathNotes = enableMathNotes
        self.showWordCountBar = showWordCountBar
        self.useBiometricsForLockedNotes = useBiometricsForLockedNotes
        self.autoLockMinutes = autoLockMinutes
    }
}
