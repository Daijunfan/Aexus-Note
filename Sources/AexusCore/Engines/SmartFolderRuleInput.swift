import Foundation

/// Optional rule-input fields that must be materialized before a final decision.
public struct SmartFolderInputRequirements: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let plainText = Self(rawValue: 1 << 0)
    public static let checklist = Self(rawValue: 1 << 1)
    public static let audioSegment = Self(rawValue: 1 << 2)
    public static let attachmentKinds = Self(rawValue: 1 << 3)
}

public struct SmartFolderChecklistState: Equatable, Sendable {
    public let hasAny: Bool
    public let hasUnchecked: Bool

    public init(hasAny: Bool, hasUnchecked: Bool) {
        self.hasAny = hasAny
        self.hasUnchecked = hasUnchecked
    }
}

/// Immutable, non-savable rule data. Nil is unknown; empty/false values are known facts.
public struct SmartFolderRuleInput: Equatable, Sendable {
    public let summary: NoteSummary
    public let plainText: String?
    public let checklist: SmartFolderChecklistState?
    public let hasAudioSegment: Bool?
    public let attachmentKinds: Set<AttachmentKind>?

    public init(
        summary: NoteSummary,
        plainText: String? = nil,
        checklist: SmartFolderChecklistState? = nil,
        hasAudioSegment: Bool? = nil,
        attachmentKinds: Set<AttachmentKind>? = nil
    ) {
        self.summary = summary
        self.plainText = plainText
        self.checklist = checklist
        self.hasAudioSegment = hasAudioSegment
        self.attachmentKinds = attachmentKinds
    }
}

public enum SmartFolderDecision: Equatable, Sendable {
    case matches
    case doesNotMatch
    case needsInput(SmartFolderInputRequirements)
}
