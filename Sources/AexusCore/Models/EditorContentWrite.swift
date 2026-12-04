import Foundation

public struct EditorWriteTicket: Hashable, Sendable {
    public let storeEpoch: UUID
    public let sequence: UInt64
    public let noteID: UUID

    public init(storeEpoch: UUID, sequence: UInt64, noteID: UUID) {
        self.storeEpoch = storeEpoch
        self.sequence = sequence
        self.noteID = noteID
    }
}

public struct EditorContentWrite: Sendable {
    public let ticket: EditorWriteTicket
    public let document: NoteDocument
    public let retainedCostBytes: Int

    public init(ticket: EditorWriteTicket, document: NoteDocument, retainedCostBytes: Int) {
        self.ticket = ticket
        self.document = document
        self.retainedCostBytes = retainedCostBytes
    }
}

public struct NoteContentChange: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let body = Self(rawValue: 1 << 0)
    public static let title = Self(rawValue: 1 << 1)
    public static let tags = Self(rawValue: 1 << 2)
    public static let outgoingLinks = Self(rawValue: 1 << 3)
    public static let tasks = Self(rawValue: 1 << 4)
    public static let attachmentMetrics = Self(rawValue: 1 << 5)
}

public struct NoteContentProjection: Equatable, Sendable {
    public let title: String
    public let snippet: String
    public let plainText: String
    public let tags: [String]
    public let hasChecklist: Bool
    public let hasAttachments: Bool
    public let hasTables: Bool
    public let hasSketches: Bool
    public let hasLinks: Bool
    public let hasMath: Bool
    public let wordCount: Int
    public let characterCount: Int
    public let thumbnailAttachmentID: UUID?

    public init(
        title: String, snippet: String, plainText: String, tags: [String],
        hasChecklist: Bool, hasAttachments: Bool, hasTables: Bool, hasSketches: Bool,
        hasLinks: Bool, hasMath: Bool, wordCount: Int, characterCount: Int,
        thumbnailAttachmentID: UUID?
    ) {
        self.title = title
        self.snippet = snippet
        self.plainText = plainText
        self.tags = tags
        self.hasChecklist = hasChecklist
        self.hasAttachments = hasAttachments
        self.hasTables = hasTables
        self.hasSketches = hasSketches
        self.hasLinks = hasLinks
        self.hasMath = hasMath
        self.wordCount = wordCount
        self.characterCount = characterCount
        self.thumbnailAttachmentID = thumbnailAttachmentID
    }
}

public struct DurableNoteContentReceipt: Equatable, Sendable {
    public let ticket: EditorWriteTicket
    public let committedAt: Date
    public let content: NoteContentProjection
    public let changes: NoteContentChange

    public init(
        ticket: EditorWriteTicket, committedAt: Date,
        content: NoteContentProjection, changes: NoteContentChange
    ) {
        self.ticket = ticket
        self.committedAt = committedAt
        self.content = content
        self.changes = changes
    }
}

public struct EditorWriteFailure: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case primaryTransaction
        case incomingLinkInput
        case incomingLinkPublication
        case incomingLinkAcquisitionOrCommit
    }

    public let stage: Stage
    public let description: String

    public init(stage: Stage, description: String) {
        self.stage = stage
        // Leave space for a replacement scalar if the UTF-8 prefix ends mid-scalar.
        self.description = String(decoding: description.utf8.prefix(2_045), as: UTF8.self)
    }
}

public enum IncomingLinkFollowup: Equatable, Sendable {
    case notRequired
    case complete
    case failed(EditorWriteFailure)
}

public enum EditorContentRejection: Equatable, Sendable {
    case noteMissing
    case noteLocked
    case noteDeleted
    case corruptExistingDocument
    case nestedTransactionUnsupported
}

public enum EditorContentOutcome: Equatable, Sendable {
    case committed(DurableNoteContentReceipt, incoming: IncomingLinkFollowup)
    case unconfirmed(EditorWriteTicket, EditorWriteFailure)
    case rejected(EditorWriteTicket, EditorContentRejection)
}
