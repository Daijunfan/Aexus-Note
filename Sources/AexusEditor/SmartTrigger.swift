import Foundation
import AexusCore

// MARK: - Smart Trigger Types

public enum SmartTriggerKind: Equatable, Sendable {
    case noteLink(prefix: String, query: String)
    case tag(query: String)
    case slashCommand(query: String)
    case taskCategory(query: String)
}

public struct SmartTriggerState: Equatable {
    public let segmentId: UUID
    public let kind: SmartTriggerKind
    public let triggerRange: NSRange
    public let caretRectInScreen: CGRect
    public let caretRectInTextView: CGRect

    public init(
        segmentId: UUID,
        kind: SmartTriggerKind,
        triggerRange: NSRange,
        caretRectInScreen: CGRect,
        caretRectInTextView: CGRect
    ) {
        self.segmentId = segmentId
        self.kind = kind
        self.triggerRange = triggerRange
        self.caretRectInScreen = caretRectInScreen
        self.caretRectInTextView = caretRectInTextView
    }
}

public enum SmartTriggerKeyAction: Equatable, Sendable {
    case moveUp
    case moveDown
    case confirm
    case dismiss
}

// MARK: - Smart Trigger Matching

struct SmartTriggerMatch: Equatable, Sendable {
    let kind: SmartTriggerKind
    let utf16Offset: Int
}

/// Matches a paragraph prefix without asking TextKit to lay out the caret.
enum SmartTriggerMatcher {
    static func match(in beforeCaret: String, paragraphStyle: ParagraphStyle) -> SmartTriggerMatch? {
        // Keep precedence and whitespace rules identical to the editor's trigger syntax.
        let trimmedLeading = beforeCaret.drop(while: { $0 == " " || $0 == "\t" })
        if trimmedLeading.hasPrefix("/") && !trimmedLeading.contains(" ") {
            let leadingSpaces = beforeCaret.count - trimmedLeading.count
            return SmartTriggerMatch(
                kind: .slashCommand(query: String(trimmedLeading.dropFirst())),
                utf16Offset: (String(beforeCaret.prefix(leadingSpaces)) as NSString).length
            )
        }

        if let openRange = beforeCaret.range(of: "[[", options: .backwards) {
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if !afterOpen.contains("]]") && !afterOpen.contains("\n") {
                return SmartTriggerMatch(
                    kind: .noteLink(prefix: "[[", query: afterOpen),
                    utf16Offset: (String(beforeCaret[..<openRange.lowerBound]) as NSString).length
                )
            }
        }

        if let openRange = beforeCaret.range(of: ">>", options: .backwards) {
            let beforeTrigger = beforeCaret[..<openRange.lowerBound]
            let validBoundary = beforeTrigger.isEmpty || beforeTrigger.last?.isWhitespace == true
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if validBoundary && !afterOpen.contains("\n") {
                return SmartTriggerMatch(
                    kind: .noteLink(prefix: ">>", query: afterOpen),
                    utf16Offset: (String(beforeTrigger) as NSString).length
                )
            }
        }

        if let hashIdx = beforeCaret.lastIndex(of: "#") {
            let beforeHash = beforeCaret[..<hashIdx]
            let afterHash = String(beforeCaret[beforeCaret.index(after: hashIdx)...])
            let validBoundary = beforeHash.isEmpty || beforeHash.last?.isWhitespace == true
            let validBody = !afterHash.contains(" ") && !afterHash.contains("#") && !afterHash.contains("\n")
            // A bare leading hash must remain available for Markdown heading input.
            let shouldOpen = validBoundary && validBody && (!beforeHash.isEmpty || !afterHash.isEmpty)
            if shouldOpen {
                return SmartTriggerMatch(
                    kind: .tag(query: afterHash),
                    utf16Offset: (String(beforeHash) as NSString).length
                )
            }
        }

        if paragraphStyle == .checklist, let openRange = beforeCaret.range(of: "::", options: .backwards) {
            let beforeTrigger = beforeCaret[..<openRange.lowerBound]
            let validBoundary = beforeTrigger.isEmpty || beforeTrigger.last?.isWhitespace == true
            let afterOpen = String(beforeCaret[openRange.upperBound...])
            if validBoundary && !afterOpen.contains("\n") && !afterOpen.contains(" ") {
                return SmartTriggerMatch(
                    kind: .taskCategory(query: afterOpen),
                    utf16Offset: (String(beforeTrigger) as NSString).length
                )
            }
        }

        return nil
    }
}
