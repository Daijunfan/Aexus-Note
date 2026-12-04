import Foundation

/// List metadata without block payloads.
public struct BlockPageSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let parentPageId: UUID?
    public let folderId: UUID?
    public let title: String
    public let icon: String
    public let coverStyle: String?
    public let isFavorite: Bool
    public let isTemplate: Bool
    public let isFullWidth: Bool
    public let isDeleted: Bool
    public let isSyncedSource: Bool
    public let linkedNoteId: UUID?
    public let sortOrder: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        parentPageId: UUID?,
        folderId: UUID?,
        title: String,
        icon: String,
        coverStyle: String?,
        isFavorite: Bool,
        isTemplate: Bool,
        isFullWidth: Bool,
        isDeleted: Bool,
        isSyncedSource: Bool,
        linkedNoteId: UUID?,
        sortOrder: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.parentPageId = parentPageId
        self.folderId = folderId
        self.title = title
        self.icon = icon
        self.coverStyle = coverStyle
        self.isFavorite = isFavorite
        self.isTemplate = isTemplate
        self.isFullWidth = isFullWidth
        self.isDeleted = isDeleted
        self.isSyncedSource = isSyncedSource
        self.linkedNoteId = linkedNoteId
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Reading-library metadata without retaining the metadata JSON payload.
public struct StudyDocumentSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let filePath: String
    public let format: StudyDocumentFormat
    public let pageCount: Int
    public let currentPage: Int
    public let readingProgress: Double
    public let paperTone: StudyPaperTone
    public let folderId: UUID?
    public let linkedMindmapId: UUID?
    public let linkedNoteId: UUID?
    public let createdAt: Date
    public let updatedAt: Date
    public let sourceURL: String?
    public let resolvedFileExtension: String?
    public let tags: [String]

    public init(
        id: UUID,
        title: String,
        filePath: String,
        format: StudyDocumentFormat,
        pageCount: Int,
        currentPage: Int,
        readingProgress: Double,
        paperTone: StudyPaperTone,
        folderId: UUID?,
        linkedMindmapId: UUID?,
        linkedNoteId: UUID?,
        createdAt: Date,
        updatedAt: Date,
        sourceURL: String?,
        resolvedFileExtension: String?,
        tags: [String]
    ) {
        self.id = id
        self.title = title
        self.filePath = filePath
        self.format = format
        self.pageCount = pageCount
        self.currentPage = currentPage
        self.readingProgress = readingProgress
        self.paperTone = paperTone
        self.folderId = folderId
        self.linkedMindmapId = linkedMindmapId
        self.linkedNoteId = linkedNoteId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sourceURL = sourceURL
        self.resolvedFileExtension = resolvedFileExtension
        self.tags = tags
    }

    public var sourceDomain: String? {
        guard let raw = sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let host = URL(string: raw)?.host?.lowercased(),
              !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Map-list metadata. storedNodeCount is a persisted statistic, not a decoded node count.
public struct MindMapDocumentSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let icon: String
    public let folderId: UUID?
    public let structureRaw: String
    public let themeId: String
    public let linkedStudyDocId: UUID?
    public let linkedNoteId: UUID?
    public let isFavorite: Bool
    public let createdAt: Date
    public let updatedAt: Date
    public let storedNodeCount: Int

    public init(
        id: UUID,
        title: String,
        icon: String,
        folderId: UUID?,
        structureRaw: String,
        themeId: String,
        linkedStudyDocId: UUID?,
        linkedNoteId: UUID?,
        isFavorite: Bool,
        createdAt: Date,
        updatedAt: Date,
        storedNodeCount: Int
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.folderId = folderId
        self.structureRaw = structureRaw
        self.themeId = themeId
        self.linkedStudyDocId = linkedStudyDocId
        self.linkedNoteId = linkedNoteId
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.storedNodeCount = storedNodeCount
    }
}

/// Diagram-list metadata without XML or SVG payloads.
public struct DrawioSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let folderId: UUID?
    public let title: String
    public let icon: String
    public let accentHex: String
    public let isPinned: Bool
    public let autoBindNewNodes: Bool
    public let syncEdgesToNoteLinks: Bool
    public let nodeCount: Int
    public let edgeCount: Int
    public let pageCount: Int
    public let sortOrder: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID,
        folderId: UUID?,
        title: String,
        icon: String,
        accentHex: String,
        isPinned: Bool,
        autoBindNewNodes: Bool,
        syncEdgesToNoteLinks: Bool,
        nodeCount: Int,
        edgeCount: Int,
        pageCount: Int,
        sortOrder: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.folderId = folderId
        self.title = title
        self.icon = icon
        self.accentHex = accentHex
        self.isPinned = isPinned
        self.autoBindNewNodes = autoBindNewNodes
        self.syncEdgesToNoteLinks = syncEdgesToNoteLinks
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
        self.pageCount = pageCount
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

