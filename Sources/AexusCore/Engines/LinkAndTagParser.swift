import Foundation

/// Computed metadata derived from a `NoteDocument` for storage, listing, and FTS5 indexing.
public struct DocumentMetrics: Sendable {
    public var title: String
    public var snippet: String
    public var plainText: String
    public var tags: [String]
    public var hasChecklist: Bool
    public var hasAttachments: Bool
    public var hasTables: Bool
    public var hasSketches: Bool
    public var hasLinks: Bool
    public var hasMath: Bool
    public var wordCount: Int
    public var characterCount: Int
    public var thumbnailAttachmentId: UUID?
}

/// Extracted wiki-style or `>>` note link target before resolving to a note ID.
public struct ParsedNoteReference: Hashable, Sendable {
    public var targetTitle: String
    public var contextSnippet: String
}

/// Parses `#tags` (including nested & CJK tags), `[[Note]]` / `>>Note` links, and plain-text metrics.
public enum LinkAndTagParser {
    private static let tagMemo = AexusTextMemo<[String]>(
        maxCount: 512, maxCostBytes: 4 * 1024 * 1024
    )
    private static let referenceMemo = AexusTextMemo<[ParsedNoteReference]>(
        maxCount: 512, maxCostBytes: 8 * 1024 * 1024
    )

    private static let tagRegex: NSRegularExpression? = {
        // Preceded by start or whitespace/opening delimiter, followed by non-space tag body.
        // Captures tag name excluding the `#` prefix.
        let pattern = #"(?:^|(?<=[\s(\[{"'“‘]))#([A-Za-z0-9_\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}][A-Za-z0-9_/\-\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]*)"#
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let wikiLinkRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"\[\[([^\[\]\n]+?)\]\]"#, options: [])
    }()

    private static let quickLinkRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[{"'“‘]))>>([^\n<>]+)"#, options: [])
    }()

    /// Cached thread-safe URL matcher avoiding `NSDataDetector` initialization on every paragraph.
    private static let urlRegex: NSRegularExpression? = {
        try? NSRegularExpression(
            pattern: #"(?i)(?:[a-z][a-z0-9+.\-]*://|www\.|mailto:)[^\s<>")\]]+"#,
            options: []
        )
    }()

    private static let tagTrimCharacters: CharacterSet = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)

    /// Extracts deduplicated `#tag` names from plain text, ignoring URLs, hex colors (`#FFF`, `#E5A900`), and Markdown headings.
    public static func extractTags(from text: String) -> [String] {
        guard text.contains("#"), let regex = tagRegex else { return [] }
        return tagMemo.value(for: text, costEstimator: { tags in
            tags.reduce(0) { $0 + MemoryLayout<String>.stride + $1.utf8.count }
        }) {
            extractTagsUncached(from: text, regex: regex)
        }
    }

    private static func extractTagsUncached(from text: String, regex: NSRegularExpression) -> [String] {
        let urlRanges = detectURLRanges(in: text)
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var seenLowercased = Set<String>()
        var ordered: [String] = []

        for match in regex.matches(in: text, options: [], range: fullRange) {
            guard match.numberOfRanges > 1 else { continue }
            let fullMatchRange = match.range(at: 0)
            let captureRange = match.range(at: 1)
            if !urlRanges.isEmpty,
               urlRanges.contains(where: { NSIntersectionRange($0, fullMatchRange).length > 0 }) {
                continue
            }

            var candidate = nsText.substring(with: captureRange)
            while candidate.hasSuffix("/") || candidate.hasSuffix("-") {
                candidate.removeLast()
            }
            guard !candidate.isEmpty else { continue }
            if isHexColorToken(candidate) || isPureDigits(candidate) {
                continue
            }

            let normalized = candidate.lowercased()
            if seenLowercased.insert(normalized).inserted {
                ordered.append(candidate)
            }
        }
        return ordered
    }

    /// Extracts all tags from both `TextRun.tagName` metadata and inline `#tag` text.
    public static func extractTags(from document: NoteDocument) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        func appendTag(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: tagTrimCharacters)
            guard !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }

        for segment in document.segments {
            if case .richText(_, let paragraphs) = segment {
                for paragraph in paragraphs {
                    for run in paragraph.runs {
                        if let tagName = run.tagName {
                            appendTag(tagName)
                        }
                    }
                    let pText = paragraph.plainText
                    if pText.contains("#") {
                        for parsed in extractTags(from: pText) {
                            appendTag(parsed)
                        }
                    }
                }
            }
        }
        return result
    }

    /// Extracts `[[Note Title]]` and `>>Note Title` references from plain text.
    public static func extractNoteReferences(from text: String) -> [ParsedNoteReference] {
        let hasWiki = text.contains("[[")
        let hasQuick = text.contains(">>")
        guard hasWiki || hasQuick else { return [] }
        return referenceMemo.value(for: text, costEstimator: { references in
            references.reduce(0) {
                $0 + MemoryLayout<ParsedNoteReference>.stride
                    + $1.targetTitle.utf8.count + $1.contextSnippet.utf8.count
            }
        }) {
            extractNoteReferencesUncached(from: text, hasWiki: hasWiki, hasQuick: hasQuick)
        }
    }

    private static func extractNoteReferencesUncached(
        from text: String, hasWiki: Bool, hasQuick: Bool
    ) -> [ParsedNoteReference] {
        var seenTitles = Set<String>()
        var refs: [ParsedNoteReference] = []

        for lineSub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let lineHasWiki = hasWiki && lineSub.contains("[[")
            let lineHasQuick = hasQuick && lineSub.contains(">>")
            guard lineHasWiki || lineHasQuick else { continue }

            let line = String(lineSub)
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }

            let nsLine = line as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let snippet = String(trimmedLine.prefix(160))

            if lineHasWiki, let wikiRegex = wikiLinkRegex {
                for match in wikiRegex.matches(in: line, options: [], range: fullRange) where match.numberOfRanges > 1 {
                    let rawTitle = nsLine.substring(with: match.range(at: 1))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = rawTitle.lowercased()
                    if !rawTitle.isEmpty && seenTitles.insert(key).inserted {
                        refs.append(ParsedNoteReference(
                            targetTitle: rawTitle,
                            contextSnippet: snippet
                        ))
                    }
                }
            }

            if lineHasQuick, let quickRegex = quickLinkRegex {
                for match in quickRegex.matches(in: line, options: [], range: fullRange) where match.numberOfRanges > 1 {
                    var rawTitle = nsLine.substring(with: match.range(at: 1))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    // Strip trailing sentence punctuation on `>>Title.`
                    while let last = rawTitle.last, ".,;:!?)".contains(last) {
                        rawTitle.removeLast()
                    }
                    rawTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = rawTitle.lowercased()
                    if !rawTitle.isEmpty && seenTitles.insert(key).inserted {
                        refs.append(ParsedNoteReference(
                            targetTitle: rawTitle,
                            contextSnippet: snippet
                        ))
                    }
                }
            }
        }
        return refs
    }

    /// Resolves both structured `InlineLink.note` runs and `[[...]]` / `>>...` text links against known notes.
    public static func extractLinks(
        sourceNoteId: UUID,
        document: NoteDocument,
        knownNotes: [Note]
    ) -> [NoteLink] {
        let targets: [(id: UUID, title: String)] = knownNotes.compactMap { note in
            guard !note.isDeleted else { return nil }
            return (note.id, note.title)
        }
        return extractLinks(sourceNoteId: sourceNoteId, document: document, noteTargets: targets)
    }

    /// Lightweight link resolver operating on `(id, title)` pairs without requiring full `NoteDocument` decodes.
    public static func extractLinks(
        sourceNoteId: UUID,
        document: NoteDocument,
        noteTargets: [(id: UUID, title: String)]
    ) -> [NoteLink] {
        var titleLookup: [String: (id: UUID, title: String)] = [:]
        var idLookup: [UUID: String] = [:]
        titleLookup.reserveCapacity(noteTargets.count)
        idLookup.reserveCapacity(noteTargets.count)

        for target in noteTargets {
            idLookup[target.id] = target.title
            let key = target.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty && titleLookup[key] == nil {
                titleLookup[key] = target
            }
        }

        var linksByTarget: [UUID: NoteLink] = [:]

        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                let pText = paragraph.plainText
                var cachedContext: String?
                func contextString() -> String {
                    if let cachedContext { return cachedContext }
                    let c = String(pText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
                    cachedContext = c
                    return c
                }

                for run in paragraph.runs {
                    if case .note(let targetId, let title)? = run.link, targetId != sourceNoteId {
                        let resolvedTitle = idLookup[targetId] ?? title
                        if linksByTarget[targetId] == nil {
                            linksByTarget[targetId] = NoteLink(
                                sourceNoteId: sourceNoteId,
                                targetNoteId: targetId,
                                targetTitle: resolvedTitle,
                                contextSnippet: contextString()
                            )
                        }
                    }
                }
                if pText.contains("[[") || pText.contains(">>") {
                    for ref in extractNoteReferences(from: pText) {
                        if let targetNote = titleLookup[ref.targetTitle.lowercased()],
                           targetNote.id != sourceNoteId,
                           linksByTarget[targetNote.id] == nil {
                            linksByTarget[targetNote.id] = NoteLink(
                                sourceNoteId: sourceNoteId,
                                targetNoteId: targetNote.id,
                                targetTitle: targetNote.title,
                                contextSnippet: ref.contextSnippet
                            )
                        }
                    }
                }
            }
        }

        return Array(linksByTarget.values).sorted {
            $0.targetTitle.localizedCaseInsensitiveCompare($1.targetTitle) == .orderedAscending
        }
    }

    // MARK: - Lossless Note Link Mutations (Flow Diagram Wiring)

    /// Appends a structured clickable inline note link (`InlineLink.note`) to `document` if not already linked.
    /// Groups diagram-created links neatly on a single trailing `"→ ..."` line so notes stay crisp and readable.
    public static func addingNoteLink(
        to document: NoteDocument,
        targetId: UUID,
        targetTitle: String,
        checkTextReferences: Bool = true
    ) -> NoteDocument {
        let trimmedTitle = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmedTitle.isEmpty ? "Untitled Note" : trimmedTitle
        let lowerTarget = displayTitle.lowercased()

        // Check if link already exists via structured InlineLink.note or [[Title]] / >>Title text reference
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                for run in paragraph.runs {
                    if case .note(let existingId, _)? = run.link, existingId == targetId {
                        return document
                    }
                }
                if checkTextReferences, !trimmedTitle.isEmpty {
                    let refs = extractNoteReferences(from: paragraph.plainText)
                    if refs.contains(where: { $0.targetTitle.lowercased() == lowerTarget }) {
                        return document
                    }
                }
            }
        }

        var updated = document
        let linkRun = TextRun(
            text: displayTitle,
            link: .note(noteId: targetId, title: displayTitle)
        )

        if let lastRichIdx = updated.segments.lastIndex(where: {
            if case .richText = $0 { return true }
            return false
        }), case .richText(let segId, var paragraphs) = updated.segments[lastRichIdx] {
            // Trim empty trailing paragraphs so links sit cleanly without gaps
            while paragraphs.count > 1,
                  let last = paragraphs.last,
                  last.style == .body,
                  last.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  last.runs.allSatisfy({ $0.link == nil }) {
                paragraphs.removeLast()
            }

            if var lastPara = paragraphs.last,
               lastPara.style == .body,
               lastPara.runs.first?.text.hasPrefix("→ ") == true {
                lastPara.runs.append(TextRun(text: "  ·  "))
                lastPara.runs.append(linkRun)
                paragraphs[paragraphs.count - 1] = lastPara
            } else {
                paragraphs.append(
                    RichParagraph(
                        style: .body,
                        runs: [TextRun(text: "→ "), linkRun]
                    )
                )
            }
            updated.segments[lastRichIdx] = .richText(id: segId, paragraphs: paragraphs)
        } else {
            updated.segments.append(
                .richText(
                    id: UUID(),
                    paragraphs: [
                        RichParagraph(
                            style: .body,
                            runs: [TextRun(text: "→ "), linkRun]
                        )
                    ]
                )
            )
        }

        return updated
    }

    /// Unlinks the target while retaining authored labels and removing generated footer links.
    public static func removingNoteLink(
        from document: NoteDocument,
        targetId: UUID,
        targetTitle: String
    ) -> NoteDocument {
        let trimmedTitle = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let escapedTitle = NSRegularExpression.escapedPattern(for: trimmedTitle)
        let wikiRegex = trimmedTitle.isEmpty
            ? nil
            : try? NSRegularExpression(pattern: #"\[\[\s*("# + escapedTitle + #")\s*\]\]"#, options: [.caseInsensitive])
        let quickRegex = trimmedTitle.isEmpty
            ? nil
            : try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[{"'“‘]))>>\s*("# + escapedTitle + #")(?=[\s.,;:!?)]*$)"#, options: [.caseInsensitive])

        var updated = document
        for segIdx in updated.segments.indices {
            guard case .richText(let segId, let paragraphs) = updated.segments[segIdx] else { continue }
            var nextParagraphs: [RichParagraph] = []
            nextParagraphs.reserveCapacity(paragraphs.count)

            for paragraph in paragraphs {
                let wasFlowLinkLine = paragraph.style == .body && paragraph.runs.first?.text == "→ "
                    && paragraph.runs.dropFirst().allSatisfy { run in
                        if case .note? = run.link { return true }
                        return run.text == "  ·  " && run.link == nil
                    }
                var filteredRuns: [TextRun] = []

                for run in paragraph.runs {
                    var copy = run
                    if case .note(let existingId, _)? = run.link, existingId == targetId {
                        if wasFlowLinkLine { continue }
                        copy.link = nil
                    }
                    if let wikiRegex, copy.text.contains("[[") {
                        let ns = copy.text as NSString
                        copy.text = wikiRegex.stringByReplacingMatches(
                            in: copy.text,
                            options: [],
                            range: NSRange(location: 0, length: ns.length),
                            withTemplate: "$1"
                        )
                    }
                    if let quickRegex, copy.text.contains(">>") {
                        let ns = copy.text as NSString
                        copy.text = quickRegex.stringByReplacingMatches(
                            in: copy.text,
                            options: [],
                            range: NSRange(location: 0, length: ns.length),
                            withTemplate: "$1"
                        )
                    }
                    filteredRuns.append(copy)
                }

                if wasFlowLinkLine {
                    // Clean up orphaned separators ("  ·  ") and drop empty "→ " flow-link lines completely.
                    let remainingLinkRuns = filteredRuns.filter { $0.link != nil }
                    if remainingLinkRuns.isEmpty {
                        continue
                    }
                    var rebuilt: [TextRun] = [TextRun(text: "→ ")]
                    for (idx, linkRun) in remainingLinkRuns.enumerated() {
                        if idx > 0 {
                            rebuilt.append(TextRun(text: "  ·  "))
                        }
                        rebuilt.append(linkRun)
                    }
                    var copy = paragraph
                    copy.runs = rebuilt
                    nextParagraphs.append(copy)
                } else {
                    var copy = paragraph
                    copy.runs = filteredRuns.isEmpty ? [TextRun(text: "")] : filteredRuns
                    nextParagraphs.append(copy)
                }
            }

            if nextParagraphs.isEmpty {
                nextParagraphs = [RichParagraph(style: .body, runs: [TextRun(text: "")])]
            }
            updated.segments[segIdx] = .richText(id: segId, paragraphs: nextParagraphs)
        }

        return updated
    }

    /// Renders a clean plain-text representation of all segments in a `NoteDocument`.
    public static func renderPlainText(from document: NoteDocument) -> String {
        var blocks: [String] = []
        blocks.reserveCapacity(document.segments.count * 2)
        for segment in document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for paragraph in paragraphs {
                    blocks.append(paragraph.plainText)
                }
            case .table(_, let data):
                let tableText = data.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !tableText.isEmpty {
                    blocks.append(tableText)
                }
            case .audio(_, _, _, let transcript):
                if let transcript, !transcript.isEmpty {
                    blocks.append(transcript)
                }
            case .bookmark(_, let url, let title, let description):
                let parts = [title, description, url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !parts.isEmpty {
                    blocks.append(parts.joined(separator: " — "))
                }
            case .latex(_, let expression):
                let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    blocks.append(trimmed)
                }
            case .drawioDiagram(_, _, let caption):
                if let caption {
                    let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        blocks.append(trimmed)
                    }
                }
            case .attachment, .sketch, .divider, .database:
                break
            }
        }
        return blocks.joined(separator: "\n")
    }

    /// Computes note title, preview snippet, word/char counts, tags, and capability flags in a single pass.
    public static func analyze(document: NoteDocument, attachments: [Attachment] = []) -> DocumentMetrics {
        AexusPerfMetrics.shared.measure(.linkParse) {
            var blocks: [String] = []
            blocks.reserveCapacity(document.segments.count * 2)

            var seenTags = Set<String>()
            var tags: [String] = []

            @inline(__always)
            func appendTag(_ raw: String) {
                let trimmed = raw.trimmingCharacters(in: tagTrimCharacters)
                guard !trimmed.isEmpty else { return }
                if seenTags.insert(trimmed.lowercased()).inserted {
                    tags.append(trimmed)
                }
            }

            var hasChecklist = false
            var hasAttachments = !attachments.isEmpty
            var hasTables = false
            var hasSketches = false
            var hasLinks = false
            var hasMath = false
            var thumbnailId = attachments.first(where: { $0.kind == .image || $0.kind == .sketch })?.id
            var fallbackLatexSnippet: String?

            for segment in document.segments {
                switch segment {
                case .richText(_, let paragraphs):
                    for paragraph in paragraphs {
                        if paragraph.style == .checklist {
                            hasChecklist = true
                        }
                        for run in paragraph.runs {
                            if let tagName = run.tagName {
                                appendTag(tagName)
                            }
                            if run.link != nil {
                                hasLinks = true
                            }
                            if run.mathResult != nil || run.latexExpression != nil {
                                hasMath = true
                            }
                        }
                        let pText = paragraph.plainText
                        blocks.append(pText)

                        if pText.contains("#") {
                            for parsed in extractTags(from: pText) {
                                appendTag(parsed)
                            }
                        }
                        if !hasLinks && (pText.contains("[[") || pText.contains(">>")) && !extractNoteReferences(from: pText).isEmpty {
                            hasLinks = true
                        }
                        if !hasMath && pText.contains("=") && MathNotesEngine.containsMathExpression(pText) {
                            hasMath = true
                        }
                    }
                case .table(_, let data):
                    hasTables = true
                    let tableText = data.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tableText.isEmpty {
                        blocks.append(tableText)
                    }
                case .attachment(_, let attachmentId, _):
                    hasAttachments = true
                    if thumbnailId == nil {
                        thumbnailId = attachments.first(where: { $0.id == attachmentId && ($0.kind == .image || $0.kind == .sketch) })?.id
                    }
                case .sketch(_, let sketchData):
                    hasSketches = true
                    if thumbnailId == nil {
                        thumbnailId = sketchData.previewAttachmentId
                    }
                case .audio(_, _, _, let transcript):
                    hasAttachments = true
                    if let transcript, !transcript.isEmpty {
                        blocks.append(transcript)
                    }
                case .bookmark(_, let url, let title, let description):
                    hasLinks = true
                    let parts = [title, description, url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        blocks.append(parts.joined(separator: " — "))
                    }
                case .latex(_, let expression):
                    hasMath = true
                    let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        blocks.append(trimmed)
                        if fallbackLatexSnippet == nil {
                            fallbackLatexSnippet = trimmed
                        }
                    }
                case .drawioDiagram(_, _, let caption):
                    if let caption {
                        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            blocks.append(trimmed)
                        }
                    }
                case .divider, .database:
                    break
                }
            }

            let plainText = blocks.joined(separator: "\n")
            var title = "New Note"
            var foundTitle = false
            var snippetParts: [String] = []
            var snippetCharCount = 0

            for rawLine in plainText.split(separator: "\n", omittingEmptySubsequences: true) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if !foundTitle {
                    title = trimmed
                    foundTitle = true
                } else if snippetCharCount < 260 {
                    snippetParts.append(trimmed)
                    snippetCharCount += trimmed.count + 1
                } else {
                    break
                }
            }

            var snippet = snippetParts.joined(separator: " ")
            if snippet.isEmpty, let fallbackLatexSnippet {
                snippet = fallbackLatexSnippet
            }

            let words = plainText.split { $0.isWhitespace || $0.isNewline }.count
            let characters = plainText.count

            return DocumentMetrics(
                title: title,
                snippet: String(snippet.prefix(240)),
                plainText: plainText,
                tags: tags,
                hasChecklist: hasChecklist,
                hasAttachments: hasAttachments,
                hasTables: hasTables,
                hasSketches: hasSketches,
                hasLinks: hasLinks,
                hasMath: hasMath,
                wordCount: words,
                characterCount: characters,
                thumbnailAttachmentId: thumbnailId
            )
        }
    }

    // MARK: - Private Helpers

    private static func detectURLRanges(in text: String) -> [NSRange] {
        guard text.contains(":") || text.range(of: "www.", options: .caseInsensitive) != nil,
              let regex = urlRegex else {
            return []
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.matches(in: text, options: [], range: range).map(\.range)
    }

    private static func isHexColorToken(_ token: String) -> Bool {
        let utf8 = token.utf8
        let count = utf8.count
        guard count == 3 || count == 4 || count == 6 || count == 8 else { return false }

        var hasDigit = false
        var hasUpper = false
        var hasLower = false
        var firstLower: UInt8 = 0
        var isUniform = true

        for byte in utf8 {
            let lowerByte: UInt8
            if byte >= 0x30 && byte <= 0x39 { // '0'...'9'
                hasDigit = true
                lowerByte = byte
            } else if byte >= 0x41 && byte <= 0x46 { // 'A'...'F'
                hasUpper = true
                lowerByte = byte + 32
            } else if byte >= 0x61 && byte <= 0x66 { // 'a'...'f'
                hasLower = true
                lowerByte = byte
            } else {
                return false
            }

            if firstLower == 0 {
                firstLower = lowerByte
            } else if lowerByte != firstLower {
                isUniform = false
            }
        }

        let allUpper = hasUpper && !hasLower
        return hasDigit || allUpper || isUniform
    }

    private static func isPureDigits(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        for scalar in token.unicodeScalars {
            if scalar.value < 0x30 || scalar.value > 0x39 {
                if !CharacterSet.decimalDigits.contains(scalar) {
                    return false
                }
            }
        }
        return true
    }
}
