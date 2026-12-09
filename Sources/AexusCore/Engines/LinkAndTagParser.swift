import Foundation

/// Computed metadata derived from a `NoteDocument` for storage, listing, and FTS5 indexing.
public struct DocumentMetrics: Sendable {
    public var title: String, snippet: String, plainText: String, tags: [String]
    public var hasChecklist: Bool, hasAttachments: Bool, hasTables: Bool, hasSketches: Bool, hasLinks: Bool, hasMath: Bool
    public var wordCount: Int, characterCount: Int, thumbnailAttachmentId: UUID?
}

/// Extracted wiki-style or `>>` note link target before resolving to a note ID.
public struct ParsedNoteReference: Hashable, Sendable {
    public var targetTitle: String, contextSnippet: String
}

/// Parses `#tags` (including nested & CJK tags), `[[Note]]` / `>>Note` links, and plain-text metrics.
public enum LinkAndTagParser {
    private static let tagMemo = AexusTextMemo<[String]>(maxCount: 512, maxCostBytes: 4 * 1024 * 1024)
    private static let referenceMemo = AexusTextMemo<[ParsedNoteReference]>(maxCount: 512, maxCostBytes: 8 * 1024 * 1024)
    private static let tagRegex = try? NSRegularExpression(
        pattern: #"(?:^|(?<=[\s(\[{"'“‘]))#([A-Za-z0-9_\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}][A-Za-z0-9_/\-\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]*)"#
    )
    private static let wikiLinkRegex = try? NSRegularExpression(pattern: #"\[\[([^\[\]\n]+?)\]\]"#)
    private static let quickLinkRegex = try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[{"'“‘]))>>([^\n<>]+)"#)
    private static let urlRegex = try? NSRegularExpression(pattern: #"(?i)(?:[a-z][a-z0-9+.\-]*://|www\.|mailto:)[^\s<>")\]]+"#)
    private static let tagTrimCharacters = CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines)

    /// Extracts deduplicated `#tag` names from plain text, ignoring URLs, hex colors, and Markdown headings.
    public static func extractTags(from text: String) -> [String] {
        guard text.contains("#"), let regex = tagRegex else { return [] }
        return tagMemo.value(for: text, costEstimator: { $0.reduce(0) { $0 + MemoryLayout<String>.stride + $1.utf8.count } }) {
            extractTagsUncached(from: text, regex: regex)
        }
    }

    private static func extractTagsUncached(from text: String, regex: NSRegularExpression) -> [String] {
        let urlRanges = detectURLRanges(in: text), nsText = text as NSString
        var seen = Set<String>(), ordered: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) where match.numberOfRanges > 1 {
            if !urlRanges.isEmpty, urlRanges.contains(where: { NSIntersectionRange($0, match.range(at: 0)).length > 0 }) { continue }
            var candidate = nsText.substring(with: match.range(at: 1))
            while candidate.hasSuffix("/") || candidate.hasSuffix("-") { candidate.removeLast() }
            guard !candidate.isEmpty, !isHexColorToken(candidate), !isPureDigits(candidate) else { continue }
            if seen.insert(candidate.lowercased()).inserted { ordered.append(candidate) }
        }
        return ordered
    }

    /// Extracts all tags from both `TextRun.tagName` metadata and inline `#tag` text.
    public static func extractTags(from document: NoteDocument) -> [String] {
        var seen = Set<String>(), result: [String] = []
        func appendTag(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: tagTrimCharacters)
            if !trimmed.isEmpty && seen.insert(trimmed.lowercased()).inserted { result.append(trimmed) }
        }
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                for run in paragraph.runs { if let tagName = run.tagName { appendTag(tagName) } }
                let pText = paragraph.plainText
                if pText.contains("#") { for parsed in extractTags(from: pText) { appendTag(parsed) } }
            }
        }
        return result
    }

    /// Extracts `[[Note Title]]` and `>>Note Title` references from plain text.
    public static func extractNoteReferences(from text: String) -> [ParsedNoteReference] {
        let hasWiki = text.contains("[["), hasQuick = text.contains(">>")
        guard hasWiki || hasQuick else { return [] }
        return referenceMemo.value(for: text, costEstimator: {
            $0.reduce(0) { $0 + MemoryLayout<ParsedNoteReference>.stride + $1.targetTitle.utf8.count + $1.contextSnippet.utf8.count }
        }) { extractNoteReferencesUncached(from: text, hasWiki: hasWiki, hasQuick: hasQuick) }
    }

    private static func extractNoteReferencesUncached(from text: String, hasWiki: Bool, hasQuick: Bool) -> [ParsedNoteReference] {
        var seenTitles = Set<String>(), refs: [ParsedNoteReference] = []
        for lineSub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let lineHasWiki = hasWiki && lineSub.contains("[["), lineHasQuick = hasQuick && lineSub.contains(">>")
            guard lineHasWiki || lineHasQuick else { continue }
            let line = String(lineSub), trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty else { continue }
            let nsLine = line as NSString, fullRange = NSRange(location: 0, length: nsLine.length), snippet = String(trimmedLine.prefix(160))

            func recordRef(_ rawTitle: String) {
                if !rawTitle.isEmpty && seenTitles.insert(rawTitle.lowercased()).inserted {
                    refs.append(ParsedNoteReference(targetTitle: rawTitle, contextSnippet: snippet))
                }
            }
            if lineHasWiki, let wikiRegex = wikiLinkRegex {
                for m in wikiRegex.matches(in: line, range: fullRange) where m.numberOfRanges > 1 {
                    recordRef(nsLine.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if lineHasQuick, let quickRegex = quickLinkRegex {
                for m in quickRegex.matches(in: line, range: fullRange) where m.numberOfRanges > 1 {
                    var raw = nsLine.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                    while let last = raw.last, ".,;:!?)".contains(last) { raw.removeLast() }
                    recordRef(raw.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        return refs
    }

    /// Resolves both structured `InlineLink.note` runs and `[[...]]` / `>>...` text links against known notes.
    public static func extractLinks(sourceNoteId: UUID, document: NoteDocument, knownNotes: [Note]) -> [NoteLink] {
        extractLinks(sourceNoteId: sourceNoteId, document: document, noteTargets: knownNotes.compactMap { $0.isDeleted ? nil : ($0.id, $0.title) })
    }

    /// Reusable normalized lookup index for resolving wiki/quick/inline note links without rebuilding per save.
    internal struct PrebuiltLinkTargets {
        let titleLookup: [String: (id: UUID, title: String)]
        let idLookup: [UUID: String]

        init(targets: [(id: UUID, title: String)]) {
            var titles: [String: (id: UUID, title: String)] = [:]
            var ids: [UUID: String] = [:]
            titles.reserveCapacity(targets.count)
            ids.reserveCapacity(targets.count)
            for target in targets {
                ids[target.id] = target.title
                let key = target.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !key.isEmpty && titles[key] == nil { titles[key] = target }
            }
            self.titleLookup = titles
            self.idLookup = ids
        }
    }

    /// Lightweight link resolver operating on `(id, title)` pairs without requiring full `NoteDocument` decodes.
    public static func extractLinks(sourceNoteId: UUID, document: NoteDocument, noteTargets: [(id: UUID, title: String)]) -> [NoteLink] {
        extractLinks(sourceNoteId: sourceNoteId, document: document, prebuiltTargets: PrebuiltLinkTargets(targets: noteTargets))
    }

    internal static func extractLinks(sourceNoteId: UUID, document: NoteDocument, prebuiltTargets: PrebuiltLinkTargets) -> [NoteLink] {
        let titleLookup = prebuiltTargets.titleLookup, idLookup = prebuiltTargets.idLookup

        var linksByTarget: [UUID: NoteLink] = [:]
        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                let pText = paragraph.plainText; var cachedContext: String?
                func contextString() -> String {
                    if let c = cachedContext { return c }
                    let c = String(pText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)); cachedContext = c; return c
                }
                for run in paragraph.runs {
                    if case .note(let targetId, let title)? = run.link, targetId != sourceNoteId, linksByTarget[targetId] == nil {
                        linksByTarget[targetId] = NoteLink(sourceNoteId: sourceNoteId, targetNoteId: targetId, targetTitle: idLookup[targetId] ?? title, contextSnippet: contextString())
                    }
                }
                if pText.contains("[[") || pText.contains(">>") {
                    for ref in extractNoteReferences(from: pText) {
                        if let target = titleLookup[ref.targetTitle.lowercased()], target.id != sourceNoteId, linksByTarget[target.id] == nil {
                            linksByTarget[target.id] = NoteLink(sourceNoteId: sourceNoteId, targetNoteId: target.id, targetTitle: target.title, contextSnippet: ref.contextSnippet)
                        }
                    }
                }
            }
        }
        return linksByTarget.values.sorted { $0.targetTitle.localizedCaseInsensitiveCompare($1.targetTitle) == .orderedAscending }
    }

    // MARK: - Lossless Note Link Mutations (Flow Diagram Wiring)

    public static func addingNoteLink(to document: NoteDocument, targetId: UUID, targetTitle: String, checkTextReferences: Bool = true) -> NoteDocument {
        let trimmedTitle = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmedTitle.isEmpty ? "Untitled Note" : trimmedTitle, lowerTarget = displayTitle.lowercased()

        for segment in document.segments {
            guard case .richText(_, let paragraphs) = segment else { continue }
            for paragraph in paragraphs {
                if paragraph.runs.contains(where: { if case .note(let id, _)? = $0.link { return id == targetId }; return false }) { return document }
                if checkTextReferences, !trimmedTitle.isEmpty, extractNoteReferences(from: paragraph.plainText).contains(where: { $0.targetTitle.lowercased() == lowerTarget }) { return document }
            }
        }

        var updated = document
        let linkRun = TextRun(text: displayTitle, link: .note(noteId: targetId, title: displayTitle))
        if let lastRichIdx = updated.segments.lastIndex(where: { if case .richText = $0 { return true }; return false }),
           case .richText(let segId, var paragraphs) = updated.segments[lastRichIdx] {
            while paragraphs.count > 1, let last = paragraphs.last, last.style == .body,
                  last.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, last.runs.allSatisfy({ $0.link == nil }) {
                paragraphs.removeLast()
            }
            if var lastPara = paragraphs.last, lastPara.style == .body, lastPara.runs.first?.text.hasPrefix("→ ") == true {
                lastPara.runs.append(contentsOf: [TextRun(text: "  ·  "), linkRun]); paragraphs[paragraphs.count - 1] = lastPara
            } else {
                paragraphs.append(RichParagraph(style: .body, runs: [TextRun(text: "→ "), linkRun]))
            }
            updated.segments[lastRichIdx] = .richText(id: segId, paragraphs: paragraphs)
        } else {
            updated.segments.append(.richText(id: UUID(), paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "→ "), linkRun])]))
        }
        return updated
    }

    public static func removingNoteLink(from document: NoteDocument, targetId: UUID, targetTitle: String) -> NoteDocument {
        let trimmedTitle = targetTitle.trimmingCharacters(in: .whitespacesAndNewlines), escapedTitle = NSRegularExpression.escapedPattern(for: trimmedTitle)
        let wikiRegex = trimmedTitle.isEmpty ? nil : try? NSRegularExpression(pattern: #"\[\[\s*("# + escapedTitle + #")\s*\]\]"#, options: [.caseInsensitive])
        let quickRegex = trimmedTitle.isEmpty ? nil : try? NSRegularExpression(pattern: #"(?:^|(?<=[\s(\[{"'“‘]))>>\s*("# + escapedTitle + #")(?=[\s.,;:!?)]*$)"#, options: [.caseInsensitive])

        var updated = document
        for segIdx in updated.segments.indices {
            guard case .richText(let segId, let paragraphs) = updated.segments[segIdx] else { continue }
            var nextParagraphs: [RichParagraph] = []; nextParagraphs.reserveCapacity(paragraphs.count)

            for paragraph in paragraphs {
                let wasFlowLinkLine = paragraph.style == .body && paragraph.runs.first?.text == "→ " && paragraph.runs.dropFirst().allSatisfy { run in
                    if case .note? = run.link { return true }
                    return run.text == "  ·  " && run.link == nil
                }
                var filteredRuns: [TextRun] = []
                for run in paragraph.runs {
                    var copy = run
                    if case .note(let existingId, _)? = run.link, existingId == targetId {
                        if wasFlowLinkLine { continue }; copy.link = nil
                    }
                    if let wikiRegex, copy.text.contains("[[") {
                        copy.text = wikiRegex.stringByReplacingMatches(in: copy.text, range: NSRange(location: 0, length: (copy.text as NSString).length), withTemplate: "$1")
                    }
                    if let quickRegex, copy.text.contains(">>") {
                        copy.text = quickRegex.stringByReplacingMatches(in: copy.text, range: NSRange(location: 0, length: (copy.text as NSString).length), withTemplate: "$1")
                    }
                    filteredRuns.append(copy)
                }

                if wasFlowLinkLine {
                    let remaining = filteredRuns.filter { $0.link != nil }
                    guard !remaining.isEmpty else { continue }
                    var rebuilt: [TextRun] = [TextRun(text: "→ ")]
                    for (idx, linkRun) in remaining.enumerated() { if idx > 0 { rebuilt.append(TextRun(text: "  ·  ")) }; rebuilt.append(linkRun) }
                    var copy = paragraph; copy.runs = rebuilt; nextParagraphs.append(copy)
                } else {
                    var copy = paragraph; copy.runs = filteredRuns.isEmpty ? [TextRun(text: "")] : filteredRuns; nextParagraphs.append(copy)
                }
            }
            if nextParagraphs.isEmpty { nextParagraphs = [RichParagraph(style: .body, runs: [TextRun(text: "")])] }
            updated.segments[segIdx] = .richText(id: segId, paragraphs: nextParagraphs)
        }
        return updated
    }

    public static func renderPlainText(from document: NoteDocument) -> String {
        var blocks: [String] = []; blocks.reserveCapacity(document.segments.count * 2)
        for segment in document.segments {
            switch segment {
            case .richText(_, let paragraphs): for p in paragraphs { blocks.append(p.plainText) }
            case .table(_, let data):
                let t = data.plainText.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { blocks.append(t) }
            case .audio(_, _, _, let transcript):
                if let transcript, !transcript.isEmpty { blocks.append(transcript) }
            case .bookmark(_, let url, let title, let description):
                let parts = [title, description, url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if !parts.isEmpty { blocks.append(parts.joined(separator: " — ")) }
            case .latex(_, let expression):
                let t = expression.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { blocks.append(t) }
            case .drawioDiagram(_, _, let caption):
                if let t = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { blocks.append(t) }
            case .attachment, .sketch, .divider, .database: break
            }
        }
        return blocks.joined(separator: "\n")
    }

    public static func analyze(document: NoteDocument, attachments: [Attachment] = []) -> DocumentMetrics {
        AexusPerfMetrics.shared.measure(.linkParse) {
            var blocks: [String] = []; blocks.reserveCapacity(document.segments.count * 2)
            var seenTags = Set<String>(), tags: [String] = []
            @inline(__always) func appendTag(_ raw: String) {
                let trimmed = raw.trimmingCharacters(in: tagTrimCharacters)
                if !trimmed.isEmpty && seenTags.insert(trimmed.lowercased()).inserted { tags.append(trimmed) }
            }

            var hasChecklist = false, hasAttachments = !attachments.isEmpty, hasTables = false
            var hasSketches = false, hasLinks = false, hasMath = false
            var thumbnailId = attachments.first(where: { $0.kind == .image || $0.kind == .sketch })?.id
            var fallbackLatexSnippet: String?

            for segment in document.segments {
                switch segment {
                case .richText(_, let paragraphs):
                    for paragraph in paragraphs {
                        if paragraph.style == .checklist { hasChecklist = true }
                        for run in paragraph.runs {
                            if let tagName = run.tagName { appendTag(tagName) }
                            if run.link != nil { hasLinks = true }
                            if run.mathResult != nil || run.latexExpression != nil { hasMath = true }
                        }
                        let pText = paragraph.plainText; blocks.append(pText)
                        if pText.contains("#") { for parsed in extractTags(from: pText) { appendTag(parsed) } }
                        if !hasLinks && (pText.contains("[[") || pText.contains(">>")) && !extractNoteReferences(from: pText).isEmpty { hasLinks = true }
                        if !hasMath && pText.contains("=") && MathNotesEngine.containsMathExpression(pText) { hasMath = true }
                    }
                case .table(_, let data):
                    hasTables = true
                    let t = data.plainText.trimmingCharacters(in: .whitespacesAndNewlines); if !t.isEmpty { blocks.append(t) }
                case .attachment(_, let attachmentId, _):
                    hasAttachments = true
                    if thumbnailId == nil { thumbnailId = attachments.first(where: { $0.id == attachmentId && ($0.kind == .image || $0.kind == .sketch) })?.id }
                case .sketch(_, let sketchData):
                    hasSketches = true; if thumbnailId == nil { thumbnailId = sketchData.previewAttachmentId }
                case .audio(_, _, _, let transcript):
                    hasAttachments = true; if let transcript, !transcript.isEmpty { blocks.append(transcript) }
                case .bookmark(_, let url, let title, let description):
                    hasLinks = true
                    let parts = [title, description, url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    if !parts.isEmpty { blocks.append(parts.joined(separator: " — ")) }
                case .latex(_, let expression):
                    hasMath = true
                    let t = expression.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { blocks.append(t); if fallbackLatexSnippet == nil { fallbackLatexSnippet = t } }
                case .drawioDiagram(_, _, let caption):
                    if let t = caption?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { blocks.append(t) }
                case .divider, .database: break
                }
            }

            let plainText = blocks.joined(separator: "\n")
            var title = "New Note", foundTitle = false, snippetParts: [String] = [], snippetCharCount = 0
            for rawLine in plainText.split(separator: "\n", omittingEmptySubsequences: true) {
                let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines); guard !trimmed.isEmpty else { continue }
                if !foundTitle { title = trimmed; foundTitle = true }
                else if snippetCharCount < 260 { snippetParts.append(trimmed); snippetCharCount += trimmed.count + 1 }
                else { break }
            }
            var snippet = snippetParts.joined(separator: " ")
            if snippet.isEmpty, let fallbackLatexSnippet { snippet = fallbackLatexSnippet }

            return DocumentMetrics(
                title: title, snippet: String(snippet.prefix(240)), plainText: plainText, tags: tags,
                hasChecklist: hasChecklist, hasAttachments: hasAttachments, hasTables: hasTables,
                hasSketches: hasSketches, hasLinks: hasLinks, hasMath: hasMath,
                wordCount: plainText.split { $0.isWhitespace || $0.isNewline }.count,
                characterCount: plainText.count, thumbnailAttachmentId: thumbnailId
            )
        }
    }

    // MARK: - Private Helpers

    private static func detectURLRanges(in text: String) -> [NSRange] {
        guard text.contains(":") || text.range(of: "www.", options: .caseInsensitive) != nil, let regex = urlRegex else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private static func isHexColorToken(_ token: String) -> Bool {
        let utf8 = token.utf8, count = utf8.count
        guard count == 3 || count == 4 || count == 6 || count == 8 else { return false }
        var hasDigit = false, hasUpper = false, hasLower = false, firstLower: UInt8 = 0, isUniform = true
        for byte in utf8 {
            let lowerByte: UInt8
            if byte >= 0x30 && byte <= 0x39 { hasDigit = true; lowerByte = byte }
            else if byte >= 0x41 && byte <= 0x46 { hasUpper = true; lowerByte = byte + 32 }
            else if byte >= 0x61 && byte <= 0x66 { hasLower = true; lowerByte = byte }
            else { return false }
            if firstLower == 0 { firstLower = lowerByte } else if lowerByte != firstLower { isUniform = false }
        }
        return hasDigit || (hasUpper && !hasLower) || isUniform
    }

    private static func isPureDigits(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { ($0.value >= 0x30 && $0.value <= 0x39) || CharacterSet.decimalDigits.contains($0) }
    }
}
