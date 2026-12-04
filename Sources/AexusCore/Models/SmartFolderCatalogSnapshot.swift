import Foundation

public struct SmartFolderDraftOverlay: Sendable {
    public let input: SmartFolderRuleInput
    public let replacesMetadata: Bool

    public init(input: SmartFolderRuleInput, replacesMetadata: Bool) {
        self.input = input
        self.replacesMetadata = replacesMetadata
    }
}

/// Positions preserve distinct stored rows whose raw primary keys decode to the same UUID.
public struct SmartFolderCatalogSnapshot: Sendable {
    /// Persisted metadata aligned with effective summaries from the same read snapshot.
    public let persistedSummaries: [NoteSummary]
    public let summaries: [NoteSummary]
    public let matchingIndicesByFolder: [UUID: [Int]]

    public init(
        persistedSummaries: [NoteSummary],
        summaries: [NoteSummary],
        matchingIndicesByFolder: [UUID: [Int]]
    ) {
        self.persistedSummaries = persistedSummaries
        self.summaries = summaries
        self.matchingIndicesByFolder = matchingIndicesByFolder
    }
}

public enum SmartFolderMaterializationError: Error, Equatable, Sendable, LocalizedError {
    case overlayIdentityMismatch(key: UUID, inputID: UUID)
    case unresolvedOverlay(noteID: UUID, requirements: SmartFolderInputRequirements)
    case unresolvedStoredInput(rawID: String, requirements: SmartFolderInputRequirements)

    public var errorDescription: String? {
        switch self {
        case .overlayIdentityMismatch(let key, let inputID):
            return "Smart-folder overlay key \(key) does not match its input \(inputID)."
        case .unresolvedOverlay(let noteID, let requirements):
            return "Smart-folder draft \(noteID) is missing required input \(requirements.rawValue)."
        case .unresolvedStoredInput(let rawID, let requirements):
            return "Smart-folder row \(rawID) is missing required input \(requirements.rawValue)."
        }
    }
}
