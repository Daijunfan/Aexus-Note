import Foundation
import AexusCore

// MARK: - Cloze Token, Parsed Result & Display Segments

/// Individual `{{c1::answer::hint}}` or `{{answer}}` occlusion token inside a Cloze string.
public struct ClozeToken: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let group: String
    public let groupNumber: Int
    public let answer: String
    public let hint: String?
    public let rawRangeLocation: Int
    public let rawRangeLength: Int

    public init(
        id: Int,
        group: String,
        groupNumber: Int,
        answer: String,
        hint: String?,
        rawRangeLocation: Int,
        rawRangeLength: Int
    ) {
        self.id = id
        self.group = group
        self.groupNumber = groupNumber
        self.answer = answer
        self.hint = hint
        self.rawRangeLocation = rawRangeLocation
        self.rawRangeLength = rawRangeLength
    }
}

/// Complete parsed representation of a Cloze-annotated text passage.
public struct ParsedCloze: Equatable, Hashable, Sendable {
    public let rawText: String
    public let hasCloze: Bool
    public let groups: [String]
    public let tokens: [ClozeToken]
    public let plainText: String

    public init(
        rawText: String,
        hasCloze: Bool,
        groups: [String],
        tokens: [ClozeToken],
        plainText: String
    ) {
        self.rawText = rawText
        self.hasCloze = hasCloze
        self.groups = groups
        self.tokens = tokens
        self.plainText = plainText
    }
}

/// Renderable inline segment for interactive Cloze mask rendering in SwiftUI.
public enum ClozeSegment: Identifiable, Equatable, Hashable, Sendable {
    case text(index: Int, content: String)
    case blank(
        index: Int,
        group: String,
        answer: String,
        hint: String?,
        isRevealed: Bool,
        isTargetGroup: Bool
    )

    public var id: Int {
        switch self {
        case .text(let index, _): return index
        case .blank(let index, _, _, _, _, _): return index
        }
    }
}

// MARK: - Pure Swift Cloze Deletion Parser & Multi-Card Generator

/// Native MarginNote / Anki-compatible Cloze deletion parser supporting:
/// - Numbered groups with hints: `{{c1::Mitochondria::organelle}}`
/// - Numbered groups without hints: `{{c2::ATP}}`
/// - Shorthand unnumbered blanks: `{{hippocampus}}` (normalized to `c1`)
/// - Multi-cloze automatic card splitting (`c1`, `c2`, `c3` -> independent flashcards where non-target groups stay visible as context)
public enum ClozeParser {
    // Matches `{{c1::answer::optional hint}}` or `{{answer::optional hint}}` without nested braces.
    private static let clozeRegex: NSRegularExpression = {
        // Group 1: optional digits in `c<digits>::`
        // Group 2: inner `answer` or `answer::hint`
        try! NSRegularExpression(pattern: #"\{\{(?:[cC]([1-9]\d{0,2})::)?([^{}]+)\}\}"#, options: [])
    }()

    /// Parses any string into `ParsedCloze` with Unicode-safe UTF-16 `Range(match.range, in: text)` slicing.
    public static func parse(_ rawText: String) -> ParsedCloze {
        guard !rawText.isEmpty, rawText.contains("{{") else {
            return ParsedCloze(rawText: rawText, hasCloze: false, groups: [], tokens: [], plainText: rawText)
        }

        let nsText = rawText as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        let matches = clozeRegex.matches(in: rawText, options: [], range: fullRange)
        guard !matches.isEmpty else {
            return ParsedCloze(rawText: rawText, hasCloze: false, groups: [], tokens: [], plainText: rawText)
        }

        var tokens: [ClozeToken] = []
        var orderedGroups: [String] = []
        var seenGroups = Set<String>()
        var plainBuilder = ""
        var cursorUTF16 = 0

        for (idx, match) in matches.enumerated() {
            guard let bodyRange = Range(match.range(at: 2), in: rawText) else { continue }
            let inner = String(rawText[bodyRange])
            let parts = inner.components(separatedBy: "::")
            let answer = parts.first ?? ""
            guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }

            let hintRaw = parts.dropFirst().joined(separator: "::").trimmingCharacters(in: .whitespacesAndNewlines)
            let hint: String? = hintRaw.isEmpty ? nil : hintRaw

            let groupNumber: Int = {
                let gRange = match.range(at: 1)
                if gRange.location != NSNotFound,
                   let swiftRange = Range(gRange, in: rawText),
                   let parsedNum = Int(rawText[swiftRange]),
                   parsedNum >= 1 {
                    return parsedNum
                }
                return 1
            }()
            let groupId = "c\(groupNumber)"

            let prefixLen = match.range.location - cursorUTF16
            if prefixLen > 0 {
                plainBuilder += nsText.substring(with: NSRange(location: cursorUTF16, length: prefixLen))
            }
            plainBuilder += answer
            cursorUTF16 = match.range.location + match.range.length

            if seenGroups.insert(groupId).inserted {
                orderedGroups.append(groupId)
            }
            tokens.append(
                ClozeToken(
                    id: idx,
                    group: groupId,
                    groupNumber: groupNumber,
                    answer: answer,
                    hint: hint,
                    rawRangeLocation: match.range.location,
                    rawRangeLength: match.range.length
                )
            )
        }

        guard !tokens.isEmpty else {
            return ParsedCloze(rawText: rawText, hasCloze: false, groups: [], tokens: [], plainText: rawText)
        }

        if cursorUTF16 < nsText.length {
            plainBuilder += nsText.substring(from: cursorUTF16)
        }

        return ParsedCloze(
            rawText: rawText,
            hasCloze: true,
            groups: orderedGroups,
            tokens: tokens,
            plainText: plainBuilder
        )
    }

    /// Builds renderable `ClozeSegment` runs for SwiftUI interactive blank cards.
    /// - When `activeGroup` is specified (e.g. `"c1"`), only tokens in `activeGroup` are treated as target blanks;
    ///   other groups (`"c2"`, `"c3"`) render their plain answer text as surrounding context.
    /// - When `activeGroup` is `nil`, all groups act as target blanks and reveal individually via `revealedGroups` or `revealAll`.
    public static func segments(
        for parsed: ParsedCloze,
        activeGroup: String? = nil,
        revealedGroups: Set<String> = [],
        revealAll: Bool = false
    ) -> [ClozeSegment] {
        guard parsed.hasCloze else {
            return parsed.rawText.isEmpty ? [] : [.text(index: 0, content: parsed.rawText)]
        }

        let nsText = parsed.rawText as NSString
        var output: [ClozeSegment] = []
        var cursorUTF16 = 0
        var nextIndex = 0

        for token in parsed.tokens {
            let prefixLen = token.rawRangeLocation - cursorUTF16
            if prefixLen > 0 {
                let chunk = nsText.substring(with: NSRange(location: cursorUTF16, length: prefixLen))
                output.append(.text(index: nextIndex, content: chunk))
                nextIndex += 1
            }

            let isTarget = (activeGroup == nil) || (token.group == activeGroup)
            if !isTarget {
                output.append(.text(index: nextIndex, content: token.answer))
                nextIndex += 1
            } else {
                let isRevealed = revealAll || revealedGroups.contains(token.group)
                output.append(
                    .blank(
                        index: nextIndex,
                        group: token.group,
                        answer: token.answer,
                        hint: token.hint,
                        isRevealed: isRevealed,
                        isTargetGroup: true
                    )
                )
                nextIndex += 1
            }
            cursorUTF16 = token.rawRangeLocation + token.rawRangeLength
        }

        if cursorUTF16 < nsText.length {
            let tail = nsText.substring(from: cursorUTF16)
            output.append(.text(index: nextIndex, content: tail))
        }
        return output
    }

    public static func segments(
        for rawText: String,
        activeGroup: String? = nil,
        revealedGroups: Set<String> = [],
        revealAll: Bool = false
    ) -> [ClozeSegment] {
        segments(
            for: parse(rawText),
            activeGroup: activeGroup,
            revealedGroups: revealedGroups,
            revealAll: revealAll
        )
    }

    /// Produces a plain-text masked front string (e.g. `"The [organelle] synthesizes ATP."`) for previews and Anki/TSV export.
    public static func renderMaskedFront(
        _ rawText: String,
        activeGroup: String? = nil
    ) -> String {
        let parsed = parse(rawText)
        guard parsed.hasCloze else { return rawText }
        return segments(for: parsed, activeGroup: activeGroup, revealAll: false).map { seg in
            switch seg {
            case .text(_, let str):
                return str
            case .blank(_, _, let answer, let hint, let revealed, _):
                if revealed { return answer }
                if let hint, !hint.isEmpty {
                    return "[\(hint)]"
                }
                return "[…]"
            }
        }.joined()
    }

    /// Produces a single-group focused Cloze markup string where ONLY `targetGroup` retains `{{cN::answer::hint}}`
    /// and all other Cloze groups are expanded to their plain answers.
    public static func isolateGroupMarkup(_ parsed: ParsedCloze, targetGroup: String) -> String {
        guard parsed.hasCloze else { return parsed.rawText }
        let nsText = parsed.rawText as NSString
        var out = ""
        var cursorUTF16 = 0

        for token in parsed.tokens {
            let prefixLen = token.rawRangeLocation - cursorUTF16
            if prefixLen > 0 {
                out += nsText.substring(with: NSRange(location: cursorUTF16, length: prefixLen))
            }
            if token.group == targetGroup {
                if let hint = token.hint, !hint.isEmpty {
                    out += "{{\(token.group)::\(token.answer)::\(hint)}}"
                } else {
                    out += "{{\(token.group)::\(token.answer)}}"
                }
            } else {
                out += token.answer
            }
            cursorUTF16 = token.rawRangeLocation + token.rawRangeLength
        }
        if cursorUTF16 < nsText.length {
            out += nsText.substring(from: cursorUTF16)
        }
        return out
    }

    /// Automatically splits a multi-cloze passage (`c1`, `c2`, ..., `cK`) into `K` independent `StudyFlashcard`s.
    /// If the input contains no Cloze markup, returns a single standard Q&A flashcard when `fallbackBack` is non-empty.
    public static func expandToFlashcards(
        text: String,
        extraBack: String = "",
        documentId: UUID? = nil,
        excerptId: UUID? = nil,
        deckName: String = "Default",
        now: Date = Date()
    ) -> [StudyFlashcard] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let parsed = parse(trimmed)
        let cleanExtra = extraBack.trimmingCharacters(in: .whitespacesAndNewlines)

        if parsed.hasCloze {
            return parsed.groups.map { group in
                let isolatedSource = isolateGroupMarkup(parsed, targetGroup: group)
                let maskedFront = renderMaskedFront(isolatedSource, activeGroup: group)
                let targetAnswers = parsed.tokens
                    .filter { $0.group == group }
                    .map(\.answer)
                    .joined(separator: " · ")

                var backParts: [String] = [parsed.plainText]
                if !targetAnswers.isEmpty && targetAnswers != parsed.plainText {
                    backParts.insert("Answer: \(targetAnswers)", at: 0)
                }
                if !cleanExtra.isEmpty && !parsed.plainText.contains(cleanExtra) {
                    backParts.append(cleanExtra)
                }

                return StudyFlashcard(
                    documentId: documentId,
                    excerptId: excerptId,
                    front: maskedFront,
                    back: backParts.joined(separator: "\n\n"),
                    clozeSource: isolatedSource,
                    deckName: deckName,
                    state: .new,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now
                )
            }
        }

        let resolvedBack = cleanExtra.isEmpty ? trimmed : cleanExtra
        return [
            StudyFlashcard(
                documentId: documentId,
                excerptId: excerptId,
                front: trimmed,
                back: resolvedBack,
                clozeSource: nil,
                deckName: deckName,
                state: .new,
                dueAt: now,
                createdAt: now,
                updatedAt: now
            )
        ]
    }

    /// Builds one or more `StudyFlashcard`s from a MarginNote `StudyExcerpt`.
    /// - Detects Cloze markup in `quoteText`, `commentText`, or `cardTitle`.
    /// - Otherwise builds a crisp Q&A card (`cardTitle` -> `quoteText + commentText`) or auto-clozes the excerpt when requested.
    public static func makeFlashcards(
        from excerpt: StudyExcerpt,
        deckName: String = "Default",
        autoClozePlainExcerpts: Bool = true,
        now: Date = Date()
    ) -> [StudyFlashcard] {
        let title = excerpt.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = excerpt.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = excerpt.commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pageNote = "(\(excerpt.pageBadgeText))"

        // 1. Explicit Cloze in quoteText or commentText or cardTitle
        for candidate in [quote, comment, title] where candidate.contains("{{") && candidate.contains("}}") {
            let parsed = parse(candidate)
            if parsed.hasCloze {
                let extraPieces = [
                    candidate != comment ? comment : "",
                    pageNote
                ].filter { !$0.isEmpty }
                return expandToFlashcards(
                    text: candidate,
                    extraBack: extraPieces.joined(separator: "\n"),
                    documentId: excerpt.documentId,
                    excerptId: excerpt.id,
                    deckName: deckName,
                    now: now
                )
            }
        }

        // 2. Title + Body Q&A card when both a distinct title and quote/comment exist
        let bodyPieces = [quote, comment].filter { !$0.isEmpty }
        let body = bodyPieces.joined(separator: "\n\n")
        if !title.isEmpty && !body.isEmpty && title != quote {
            return [
                StudyFlashcard(
                    documentId: excerpt.documentId,
                    excerptId: excerpt.id,
                    front: title,
                    back: "\(body)\n\n\(pageNote)",
                    clozeSource: nil,
                    deckName: deckName,
                    state: .new,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now
                )
            ]
        }

        // 3. Plain quote or note: optionally generate smart auto-cloze so review is immediately engaging
        let sourceText = !quote.isEmpty ? quote : (!comment.isEmpty ? comment : title)
        guard !sourceText.isEmpty else { return [] }

        if autoClozePlainExcerpts {
            let clozed = autoCloze(from: sourceText)
            let extraPieces = [
                (!quote.isEmpty && !comment.isEmpty) ? comment : "",
                pageNote
            ].filter { !$0.isEmpty }
            return expandToFlashcards(
                text: clozed,
                extraBack: extraPieces.joined(separator: "\n"),
                documentId: excerpt.documentId,
                excerptId: excerpt.id,
                deckName: deckName,
                now: now
            )
        }

        return [
            StudyFlashcard(
                documentId: excerpt.documentId,
                excerptId: excerpt.id,
                front: excerpt.displayTitle,
                back: "\(sourceText)\n\n\(pageNote)",
                clozeSource: nil,
                deckName: deckName,
                state: .new,
                dueAt: now,
                createdAt: now,
                updatedAt: now
            )
        ]
    }

    /// Wraps a selected `NSRange` of `source` into `{{cN::selected::hint}}` with automatic group numbering.
    public static func wrapSelection(
        in source: String,
        nsRange: NSRange,
        hint: String? = nil,
        sameGroupAsHighest: Bool = false
    ) -> (updatedText: String, group: String)? {
        let nsSource = source as NSString
        guard nsRange.location >= 0,
              nsRange.length > 0,
              nsRange.location + nsRange.length <= nsSource.length else {
            return nil
        }

        let rawSelected = nsSource.substring(with: nsRange)
        let trimmedSelected = rawSelected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSelected.isEmpty,
              !trimmedSelected.contains("{"),
              !trimmedSelected.contains("}") else {
            return nil
        }

        let leadingOffset = (rawSelected as NSString).range(of: trimmedSelected).location
        let realStart = nsRange.location + max(0, leadingOffset)
        let realLength = (trimmedSelected as NSString).length

        let existing = parse(source)
        let highestNum = existing.tokens.map(\.groupNumber).max() ?? 0
        let nextNum: Int
        if sameGroupAsHighest {
            nextNum = max(1, highestNum)
        } else {
            nextNum = min(999, highestNum + 1)
        }
        let group = "c\(nextNum)"
        let cleanHint = hint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let replacement = cleanHint.isEmpty
            ? "{{\(group)::\(trimmedSelected)}}"
            : "{{\(group)::\(trimmedSelected)::\(cleanHint)}}"

        let updated = nsSource.replacingCharacters(
            in: NSRange(location: realStart, length: realLength),
            with: replacement
        )
        return (updated, group)
    }

    /// Generates an instant Cloze string from a plain sentence/paragraph (matching Aexus-Bot's `buildAutoCloze`).
    public static func autoCloze(from rawText: String, hint: String? = nil) -> String {
        let normalized = rawText
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return "" }
        if parse(normalized).hasCloze { return normalized }

        let hintSuffix: String = {
            guard let hint, !hint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
            return "::\(hint.trimmingCharacters(in: .whitespacesAndNewlines))"
        }()

        let words = normalized.split(separator: " ").map(String.init)
        if words.count >= 5 {
            // Prefer key phrase after copula ("is", "are", "means", "refers to") or middle conceptual span
            let start = max(1, Int(Double(words.count) * 0.32))
            let span = min(3, max(1, Int(Double(words.count) * 0.28)))
            let safeEnd = min(words.count, start + span)
            let head = words[0..<start].joined(separator: " ")
            let target = words[start..<safeEnd].joined(separator: " ")
            let tail = safeEnd < words.count ? " " + words[safeEnd..<words.count].joined(separator: " ") : ""
            return "\(head) {{c1::\(target)\(hintSuffix)}}\(tail)"
        }

        // CJK or compact phrase handling using Character indices (never splits grapheme clusters)
        let chars = Array(normalized)
        if chars.count >= 8 {
            // Prefer clause after "是" / "为" / "指" / "：" when present
            for marker: Character in ["：", ":", "是", "指", "为"] {
                if let idx = chars.firstIndex(of: marker), idx + 2 < chars.count {
                    let targetStart = idx + 1
                    let maxSpan = min(10, chars.count - targetStart)
                    var targetEnd = targetStart + maxSpan
                    for pIdx in targetStart..<targetEnd {
                        if ["，", "。", "；", ",", ".", ";"].contains(chars[pIdx]) && pIdx > targetStart + 1 {
                            targetEnd = pIdx
                            break
                        }
                    }
                    let prefix = String(chars[0..<targetStart])
                    let target = String(chars[targetStart..<targetEnd]).trimmingCharacters(in: .whitespaces)
                    let suffix = String(chars[targetEnd..<chars.count])
                    if !target.isEmpty {
                        return "\(prefix){{c1::\(target)\(hintSuffix)}}\(suffix)"
                    }
                }
            }

            let cutStart = max(1, chars.count / 3)
            let cutLen = min(8, max(2, chars.count / 3))
            let cutEnd = min(chars.count, cutStart + cutLen)
            let head = String(chars[0..<cutStart])
            let target = String(chars[cutStart..<cutEnd])
            let tail = String(chars[cutEnd..<chars.count])
            return "\(head){{c1::\(target)\(hintSuffix)}}\(tail)"
        }

        return "{{c1::\(normalized)\(hintSuffix)}}"
    }
}

// MARK: - StudyRepository Cloze Batch Generation Extension

extension StudyRepository {
    /// Generates and persists FSRS flashcards from `excerpts` (skipping excerpts that already have flashcards unless `regenerateExisting` is true).
    @discardableResult
    public func generateFlashcardsFromExcerpts(
        _ excerpts: [StudyExcerpt],
        deckName: String = "Default",
        autoClozePlainExcerpts: Bool = true,
        regenerateExisting: Bool = false,
        now: Date = Date()
    ) throws -> [StudyFlashcard] {
        guard !excerpts.isEmpty else { return [] }
        let existingCards = try fetchAllFlashcards()
        let existingExcerptIds = Set(existingCards.compactMap(\.excerptId))

        var generated: [StudyFlashcard] = []
        for excerpt in excerpts {
            if !regenerateExisting && existingExcerptIds.contains(excerpt.id) {
                continue
            }
            if regenerateExisting {
                let stale = existingCards.filter { $0.excerptId == excerpt.id }
                for s in stale {
                    try deleteFlashcard(id: s.id)
                }
            }
            let cards = ClozeParser.makeFlashcards(
                from: excerpt,
                deckName: deckName,
                autoClozePlainExcerpts: autoClozePlainExcerpts,
                now: now
            )
            generated.append(contentsOf: cards)
        }

        if !generated.isEmpty {
            try saveFlashcardsBatch(generated, preserveUpdatedAt: true)
        }
        return generated
    }
}
