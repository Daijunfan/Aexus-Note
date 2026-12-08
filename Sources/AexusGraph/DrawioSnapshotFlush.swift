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
        case .canvasUnavailable: return "The Pad canvas is unavailable; its snapshot was not confirmed."
        case .canvasChanged: return "The Pad canvas changed while its snapshot was being captured."
        case .canvasBusy: return "The Pad canvas still has pending changes to apply."
        case .compositionInProgress: return "The Pad editor is still composing text."
        case .malformedSnapshot: return "The Pad bridge returned an incomplete snapshot."
        case .captureUnconfirmed: return "The Pad snapshot capture could not be confirmed for its original canvas."
        case .persistenceUnavailable: return "The Pad snapshot persistence owner is unavailable."
        case .flushAlreadyInProgress: return "A checked Pad snapshot flush is already in progress."
        case .timedOut: return "The Pad snapshot request did not complete."
        case .unresolvedSnapshots(let count): return "\(count) Pad snapshot failure(s) remain unresolved."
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
