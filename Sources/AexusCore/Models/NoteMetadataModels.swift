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
    public var attachments: [Attachment]?

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "doc.text",
        description: String = "",
        document: NoteDocument,
        isBuiltIn: Bool = false,
        attachments: [Attachment]? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.description = description
        self.document = document
        self.isBuiltIn = isBuiltIn
        self.attachments = attachments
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

    public var localizedDisplayName: String {
        switch self {
        case .system: return L10n.t("跟随系统", "System")
        case .light: return L10n.t("浅色", "Light")
        case .dark: return L10n.t("深色", "Dark")
        }
    }
}

/// Global user preferences persisted in SQLite metadata.
public struct AppSettings: Codable, Hashable, Sendable {
    public static let minZoomScale: CGFloat = 0.70
    public static let maxZoomScale: CGFloat = 2.00
    public static let zoomStep: CGFloat = 0.10

    public var appearance: AppAppearance
    public var accentColorHex: String
    public var defaultSort: NoteSortOption
    public var sortDirection: SortDirection
    public var groupByDate: Bool
    public var newNoteStartsWith: ParagraphStyle
    public var defaultFontSize: CGFloat
    public var zoomScale: CGFloat
    public var sortCheckedItemsToBottom: Bool
    public var enableMarkdownShortcuts: Bool
    public var enableMathNotes: Bool
    public var showWordCountBar: Bool
    public var useBiometricsForLockedNotes: Bool
    public var autoLockMinutes: Int
    public var taskCompletionGraceDelay: Double
    public var language: AppLanguage

    public init(
        appearance: AppAppearance = .light,
        accentColorHex: String = "#E5A900",
        defaultSort: NoteSortOption = .dateEdited,
        sortDirection: SortDirection = .descending,
        groupByDate: Bool = true,
        newNoteStartsWith: ParagraphStyle = .body,
        defaultFontSize: CGFloat = 18,
        zoomScale: CGFloat = 1.0,
        sortCheckedItemsToBottom: Bool = false,
        enableMarkdownShortcuts: Bool = true,
        enableMathNotes: Bool = true,
        showWordCountBar: Bool = true,
        useBiometricsForLockedNotes: Bool = true,
        autoLockMinutes: Int = 5,
        taskCompletionGraceDelay: Double = 0.0,
        language: AppLanguage = .system
    ) {
        self.appearance = appearance
        self.accentColorHex = accentColorHex
        self.defaultSort = defaultSort
        self.sortDirection = sortDirection
        self.groupByDate = groupByDate
        self.newNoteStartsWith = newNoteStartsWith
        self.defaultFontSize = defaultFontSize
        self.zoomScale = Self.clampedZoomScale(zoomScale)
        self.sortCheckedItemsToBottom = sortCheckedItemsToBottom
        self.enableMarkdownShortcuts = enableMarkdownShortcuts
        self.enableMathNotes = enableMathNotes
        self.showWordCountBar = showWordCountBar
        self.useBiometricsForLockedNotes = useBiometricsForLockedNotes
        self.autoLockMinutes = autoLockMinutes
        self.taskCompletionGraceDelay = taskCompletionGraceDelay
        self.language = language
    }

    public static func clampedZoomScale(_ raw: CGFloat) -> CGFloat {
        guard raw.isFinite else { return 1.0 }
        let clamped = min(maxZoomScale, max(minZoomScale, raw))
        return (clamped * 100.0).rounded() / 100.0
    }

    public var clampedZoomScale: CGFloat {
        Self.clampedZoomScale(zoomScale)
    }

    public var zoomPercentage: Int {
        Int((clampedZoomScale * 100.0).rounded())
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case accentColorHex
        case defaultSort
        case sortDirection
        case groupByDate
        case newNoteStartsWith
        case defaultFontSize
        case zoomScale
        case sortCheckedItemsToBottom
        case enableMarkdownShortcuts
        case enableMathNotes
        case showWordCountBar
        case useBiometricsForLockedNotes
        case autoLockMinutes
        case taskCompletionGraceDelay
        case language
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .light
        self.accentColorHex = try container.decodeIfPresent(String.self, forKey: .accentColorHex) ?? "#E5A900"
        self.defaultSort = try container.decodeIfPresent(NoteSortOption.self, forKey: .defaultSort) ?? .dateEdited
        self.sortDirection = try container.decodeIfPresent(SortDirection.self, forKey: .sortDirection) ?? .descending
        self.groupByDate = try container.decodeIfPresent(Bool.self, forKey: .groupByDate) ?? true
        self.newNoteStartsWith = try container.decodeIfPresent(ParagraphStyle.self, forKey: .newNoteStartsWith) ?? .body
        self.defaultFontSize = try container.decodeIfPresent(CGFloat.self, forKey: .defaultFontSize) ?? 18
        let rawZoom = try container.decodeIfPresent(CGFloat.self, forKey: .zoomScale) ?? 1.0
        self.zoomScale = Self.clampedZoomScale(rawZoom)
        self.sortCheckedItemsToBottom = try container.decodeIfPresent(Bool.self, forKey: .sortCheckedItemsToBottom) ?? false
        self.enableMarkdownShortcuts = try container.decodeIfPresent(Bool.self, forKey: .enableMarkdownShortcuts) ?? true
        self.enableMathNotes = try container.decodeIfPresent(Bool.self, forKey: .enableMathNotes) ?? true
        self.showWordCountBar = try container.decodeIfPresent(Bool.self, forKey: .showWordCountBar) ?? true
        self.useBiometricsForLockedNotes = try container.decodeIfPresent(Bool.self, forKey: .useBiometricsForLockedNotes) ?? true
        self.autoLockMinutes = try container.decodeIfPresent(Int.self, forKey: .autoLockMinutes) ?? 5
        self.taskCompletionGraceDelay = try container.decodeIfPresent(Double.self, forKey: .taskCompletionGraceDelay) ?? 0.0
        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
    }
}
