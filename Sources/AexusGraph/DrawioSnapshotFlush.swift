import Foundation

/// Failures reported by the additive, persistence-aware canvas flush.
public enum DrawioSnapshotFlushError: LocalizedError, Sendable {
    case canvasUnavailable
    case canvasChanged
    case canvasBusy
    case compositionInProgress
    case malformedSnapshot
    case captureUnconfirmed
    case persistenceUnavailable
    case flushAlreadyInProgress
    case timedOut
    case unresolvedSnapshots(Int)

    public var errorDescription: String? {
        switch self {
        case .canvasUnavailable: return "The Draw.io canvas is unavailable; its snapshot was not confirmed."
        case .canvasChanged: return "The Draw.io canvas changed while its snapshot was being captured."
        case .canvasBusy: return "The Draw.io canvas still has pending changes to apply."
        case .compositionInProgress: return "The Draw.io editor is still composing text."
        case .malformedSnapshot: return "The Draw.io bridge returned an incomplete snapshot."
        case .captureUnconfirmed: return "The Draw.io snapshot capture could not be confirmed for its original canvas."
        case .persistenceUnavailable: return "The Draw.io snapshot persistence owner is unavailable."
        case .flushAlreadyInProgress: return "A checked Draw.io snapshot flush is already in progress."
        case .timedOut: return "The Draw.io snapshot request did not complete."
        case .unresolvedSnapshots(let count): return "\(count) Draw.io snapshot failure(s) remain unresolved."
        }
    }
}

@MainActor
final class DrawioSnapshotFlushCompletion {
    private var completion: (@MainActor (Result<Void, Error>) -> Void)?

    init(_ completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        self.completion = completion
    }

    var isPending: Bool { completion != nil }

    func finish(_ result: Result<Void, Error>) {
        guard let completion else { return }
        self.completion = nil
        completion(result)
    }
}
