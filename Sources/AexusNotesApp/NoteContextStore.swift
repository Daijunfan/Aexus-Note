import Combine
import AexusCore

/// Inspector and related-document state observed only by its consuming views.
@MainActor
public final class NoteContextStore: ObservableObject {
    @Published public var backlinks: [NoteLink] = []
    @Published public var outgoingLinks: [NoteLink] = []
    @Published public var versions: [NoteVersion] = []
    @Published public var drawioBacklinks: [DrawioNoteBacklink] = []
    @Published public var crossLinks: [ResolvedCrossLinkSummary] = []

    public init() {}
}
