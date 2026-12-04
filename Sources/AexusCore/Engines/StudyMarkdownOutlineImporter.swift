import Foundation

// MARK: - Markdown / Indented Text Outline Importer (Ported from StudyOutlineView.tsx)

public struct ParsedMarkdownOutlineEntry: Equatable, Sendable {
    public let tempIndex: Int
    public let parentTempIndex: Int?
    public let title: String
    public let quoteText: String
    public let commentText: String
    public let tags: [String]
}

public enum StudyMarkdownOutlineImporter {
    public static func makeExcerpts(
        from markdown: String, document: StudyDocument, pageIndex: Int, preferOriginalPage: Bool = true,
        parentId: UUID? = nil, startingSortOrder: Int = 0, snapshotDirectory: URL? = nil
    ) -> [StudyExcerpt] {
        StudyMarkdownReport.importExcerpts(
            from: markdown, document: document, pageIndex: pageIndex, preferOriginalPage: preferOriginalPage,
            parentId: parentId, startingSortOrder: startingSortOrder, snapshotDirectory: snapshotDirectory
        ) ?? makeExcerpts(from: markdown, documentId: document.id, pageIndex: pageIndex,
                          parentId: parentId, startingSortOrder: startingSortOrder)
    }

    /// Parses Markdown headings (`#` ~ `######`), indented bullets (`-`, `*`, `1.`), and `>` blockquotes
    /// into a clean parent-indexed hierarchy ready for batch card creation.
    public static func parse(_ rawText: String) -> [ParsedMarkdownOutlineEntry] {
        let lines = rawText.components(separatedBy: .newlines)
        struct WorkingEntry {
            var level: Int
            var isHeading: Bool
            var title: String
            var quoteLines: [String] = []
            var commentLines: [String] = []
            var tags: [String] = []
            var parentIndex: Int?
        }

        var items: [WorkingEntry] = []
        // Stack of (effectiveDepth, entryIndex)
        var headingStack: [(level: Int, index: Int)] = []
        var bulletStack: [(indent: Int, index: Int)] = []

        for rawLine in lines {
            let trimmedRight = rawLine.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
            let trimmed = trimmedRight.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            // Quote attached to most recent item
            if trimmed.hasPrefix(">") && !items.isEmpty {
                let q = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !q.isEmpty {
                    items[items.count - 1].quoteLines.append(q)
                }
                continue
            }

            // Markdown Heading `# ...`
            if let headingMatch = parseHeading(trimmed) {
                while let last = headingStack.last, last.level >= headingMatch.level {
                    headingStack.removeLast()
                }
                let parentIdx = headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: headingMatch.title)
                let newIdx = items.count
                items.append(
                    WorkingEntry(
                        level: headingMatch.level,
                        isHeading: true,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
                headingStack.append((headingMatch.level, newIdx))
                bulletStack.removeAll()
                continue
            }

            // Indented bullet or numbered item
            if let bulletMatch = parseBullet(rawLine) {
                while let last = bulletStack.last, last.indent >= bulletMatch.indent {
                    bulletStack.removeLast()
                }
                let parentIdx = bulletStack.last?.index ?? headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: bulletMatch.title)
                let newIdx = items.count
                items.append(
                    WorkingEntry(
                        level: bulletMatch.indent,
                        isHeading: false,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
                bulletStack.append((bulletMatch.indent, newIdx))
                continue
            }

            // Plain line: attach as comment if preceded by heading/bullet and indented, else top-level topic
            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if leadingSpaces >= 2, !items.isEmpty {
                items[items.count - 1].commentLines.append(trimmed)
            } else {
                let parentIdx = headingStack.last?.index
                let (cleanTitle, tags) = extractInlineTags(from: trimmed)
                items.append(
                    WorkingEntry(
                        level: 1,
                        isHeading: false,
                        title: cleanTitle,
                        tags: tags,
                        parentIndex: parentIdx
                    )
                )
            }
        }

        return items.enumerated().map { idx, item in
            ParsedMarkdownOutlineEntry(
                tempIndex: idx,
                parentTempIndex: item.parentIndex,
                title: item.title.isEmpty ? "Untitled Topic" : item.title,
                quoteText: item.quoteLines.joined(separator: "\n"),
                commentText: item.commentLines.joined(separator: "\n"),
                tags: item.tags
            )
        }
    }

    public static func makeExcerpts(
        from markdown: String,
        documentId: UUID,
        pageIndex: Int,
        parentId: UUID? = nil,
        startingSortOrder: Int = 0
    ) -> [StudyExcerpt] {
        var ids: [Int: UUID] = [:]
        return parse(markdown).map { entry in
            let id = UUID()
            ids[entry.tempIndex] = id
            return StudyExcerpt(
                id: id,
                documentId: documentId,
                parentId: entry.parentTempIndex.flatMap { ids[$0] } ?? parentId,
                kind: entry.quoteText.isEmpty ? .noteCard : .text,
                pageIndex: pageIndex,
                quoteText: entry.quoteText,
                cardTitle: entry.title,
                commentText: entry.commentText,
                colorHex: StudyHighlightPalette.swatches[entry.tempIndex % StudyHighlightPalette.swatches.count].hex,
                tags: entry.tags,
                sortOrder: startingSortOrder + entry.tempIndex
            )
        }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, title: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (hashes, title)
    }

    private static func parseBullet(_ rawLine: String) -> (indent: Int, title: String)? {
        var spaceEquivalent = 0
        var consumed = 0
        for ch in rawLine {
            if ch == " " {
                spaceEquivalent += 1
                consumed += 1
            } else if ch == "\t" {
                spaceEquivalent += 2
                consumed += 1
            } else {
                break
            }
        }
        let remainder = String(rawLine.dropFirst(consumed))
        if remainder.hasPrefix("- ") || remainder.hasPrefix("* ") || remainder.hasPrefix("+ ") {
            var body = String(remainder.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("[ ] ") || body.lowercased().hasPrefix("[x] ") {
                body = String(body.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
            return body.isEmpty ? nil : (spaceEquivalent / 2, body)
        }
        if let dotRange = remainder.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
            let body = String(remainder[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : (spaceEquivalent / 2, body)
        }
        return nil
    }

    private static func extractInlineTags(from raw: String) -> (cleanTitle: String, tags: [String]) {
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s)#([A-Za-z0-9_\-\u4E00-\u9FA5/]+)"#) else {
            return (raw, [])
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (raw, []) }

        var tags: [String] = []
        for match in matches {
            let tag = ns.substring(with: match.range(at: 1))
            if !tags.contains(tag) {
                tags.append(tag)
            }
        }
        let stripped = regex.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        ).trimmingCharacters(in: .whitespaces)
        return (stripped.isEmpty ? raw : stripped, tags)
    }
}
