import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

public enum ImportExportError: Error, LocalizedError, Sendable {
    case unsupportedFormat(String), encodingFailed, pdfRenderFailed, fileReadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): "Unsupported file format: \(ext)"
        case .encodingFailed: "Failed to encode note content."
        case .pdfRenderFailed: "Failed to generate PDF output."
        case .fileReadFailed(let msg): "Failed to read file: \(msg)"
        }
    }
}

public final class ImportExportService: Sendable {
    private static let headingDetectRegex = try? NSRegularExpression(pattern: #"^#{1,6}\s+\S"#), checklistDetectRegex = try? NSRegularExpression(pattern: #"^[-*+]\s+\[[ xX]\]\s+"#), numberedDetectRegex = try? NSRegularExpression(pattern: #"^\d+\.\s+\S"#)
    private static let inlineBoldRegex = try? NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#), inlineStrikeRegex = try? NSRegularExpression(pattern: #"~~[^~\n]+~~"#), inlineCodeRegex = try? NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let inlineLinkRegex = try? NSRegularExpression(pattern: #"\[[^\]\n]+\]\(https?://[^\s)\n]+\)"#), inlineParenMathRegex = try? NSRegularExpression(pattern: #"\\\([^\n]+\\\)"#)
    private static let inlineItalicRegex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_*])\*[^\s*\n](?:[^*\n]*[^\s*\n])?\*(?![A-Za-z0-9_*])"#)

    public init() {}

    // MARK: - Exports

    public func exportPlainText(_ note: Note) -> String {
        let rendered = LinkAndTagParser.renderPlainText(from: note.document)
        return rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note.title : rendered
    }

    public func exportMarkdown(_ note: Note) -> String {
        var lines: [String] = []
        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                var numberedIndex = 1
                for p in paragraphs {
                    let indent = String(repeating: "  ", count: max(0, p.indentLevel)), text = renderMarkdownRuns(p.runs)
                    if p.style == .numberedList {
                        lines.append("\(indent)\(numberedIndex). \(text)"); numberedIndex += 1
                    } else {
                        numberedIndex = 1
                        let line: String
                        switch p.style {
                        case .title: line = "# \(text)"
                        case .heading: line = "## \(text)"
                        case .subheading: line = "### \(text)"
                        case .body: line = "\(indent)\(text)"
                        case .monostyled: line = "```\(p.codeLanguage ?? "")\n\(p.plainText)\n```"
                        case .blockQuote: line = "\(indent)> \(text)"
                        case .checklist: line = "\(indent)- [\(p.isChecked ? "x" : " ")] \(text)"
                        case .bulletList, .dashedList, .numberedList: line = "\(indent)- \(text)"
                        }
                        lines.append(line)
                    }
                }
            case .table(_, let data) where !data.rows.isEmpty:
                let cols = data.columnCount
                for (idx, row) in data.rows.enumerated() {
                    lines.append("| " + (row + Array(repeating: "", count: max(0, cols - row.count))).joined(separator: " | ") + " |")
                    if idx == 0 { lines.append("| " + Array(repeating: "---", count: max(1, cols)).joined(separator: " | ") + " |") }
                }
            case .table: break
            case .attachment(_, let id, _): lines.append("![Attachment](\(id.uuidString))")
            case .sketch: lines.append("_[Inline Sketch]_")
            case .audio(_, _, let duration, let transcript):
                let secs = Int(duration.rounded())
                lines.append(transcript.flatMap { $0.isEmpty ? nil : "_[Audio Recording (\(secs)s)]: \($0)_" } ?? "_[Audio Recording (\(secs)s)]_")
            case .bookmark(_, let url, let title, _): lines.append("[\(title ?? url)](\(url))")
            case .divider: lines.append("---")
            case .database(_, let id, let view): lines.append("_[Embedded Database (\(view?.displayName ?? "Default")): \(id.uuidString)]_")
            case .drawioDiagram(_, let id, let caption): lines.append("_[Embedded Aexus Pad Diagram (\(caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Aexus Pad Diagram")): \(id.uuidString)]_")
            case .latex(_, let expr): lines.append("$$\n\(expr)\n$$")
            }
        }
        return lines.joined(separator: "\n")
    }

    public func exportHTML(_ note: Note) -> String {
        var bodyParts: [String] = []
        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for p in paragraphs {
                    let inner = renderHTMLRuns(p.runs), indentPx = max(0, p.indentLevel) * 20
                    let s = indentPx > 0 ? " style=\"margin-left:\(indentPx)px\"" : ""
                    let part: String
                    switch p.style {
                    case .title: part = "<h1\(s)>\(inner)</h1>"
                    case .heading: part = "<h2\(s)>\(inner)</h2>"
                    case .subheading: part = "<h3\(s)>\(inner)</h3>"
                    case .body: part = "<p\(s)>\(inner.isEmpty ? "&nbsp;" : inner)</p>"
                    case .monostyled: part = "<pre\(s)><code>\(escapeHTML(p.plainText))</code></pre>"
                    case .blockQuote: part = "<blockquote\(s)>\(inner)</blockquote>"
                    case .checklist: part = "<div class=\"checklist\"\(s)><input type=\"checkbox\" disabled\(p.isChecked ? " checked" : "")> <span\(p.isChecked ? " class=\"checked\"" : "")>\(inner)</span></div>"
                    case .bulletList, .dashedList: part = "<ul\(s)><li>\(inner)</li></ul>"
                    case .numberedList: part = "<ol\(s)><li>\(inner)</li></ol>"
                    }
                    bodyParts.append(part)
                }
            case .table(_, let data):
                let rows = data.rows.enumerated().map { rIdx, row in
                    let tag = (rIdx == 0 && data.hasHeaderRow) ? "th" : "td"
                    return "<tr>" + row.map { "<\(tag)>\(escapeHTML($0))</\(tag)>" }.joined() + "</tr>"
                }.joined()
                bodyParts.append("<table>\(rows)</table>")
            case .attachment(_, let id, _): bodyParts.append("<p class=\"attachment\">Attachment: \(id.uuidString)</p>")
            case .sketch: bodyParts.append("<p class=\"attachment\">[Sketch]</p>")
            case .audio(_, _, let duration, let transcript): bodyParts.append("<p class=\"attachment\">\(escapeHTML(transcript ?? "Audio Recording (\(Int(duration.rounded()))s)"))</p>")
            case .bookmark(_, let url, let title, let desc): bodyParts.append("<div class=\"bookmark\"><a href=\"\(escapeHTML(url))\">\(escapeHTML(title ?? url))</a>\(desc.map { "<div class=\"bookmark-desc\">\(escapeHTML($0))</div>" } ?? "")</div>")
            case .divider: bodyParts.append("<hr>")
            case .database(_, let id, let view): bodyParts.append("<div class=\"embedded-database\" data-database-id=\"\(escapeHTML(id.uuidString))\">[Embedded Database: \(escapeHTML(view?.displayName ?? "Default"))]</div>")
            case .drawioDiagram(_, let id, let caption): bodyParts.append("<div class=\"embedded-drawio\" data-diagram-id=\"\(escapeHTML(id.uuidString))\">[Embedded Aexus Pad: \(escapeHTML(caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Aexus Pad Diagram"))]</div>")
            case .latex(_, let expr): bodyParts.append("<div class=\"math-block\">$$\(escapeHTML(expr))$$</div>")
            }
        }
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>\(escapeHTML(note.title))</title><style>
        body{font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif;max-width:740px;margin:40px auto;padding:0 24px;color:#1c1c1e;line-height:1.6}h1{font-size:28px;margin-bottom:12px}h2{font-size:21px;margin-top:22px}h3{font-size:17px;margin-top:16px}
        pre{background:#f4f4f6;padding:12px 14px;border-radius:8px;overflow-x:auto;font-family:ui-monospace,SFMono-Regular,Menlo,monospace}code{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;background:#f0f0f2;padding:1px 4px;border-radius:4px}blockquote{border-left:3px solid #e5a900;padding-left:12px;color:#555;margin-left:0}
        table{border-collapse:collapse;width:100%;margin:14px 0}th,td{border:1px solid #d1d1d6;padding:8px 10px;text-align:left}th{background:#fbf5db}.checked{text-decoration:line-through;color:#8e8e93}hr{border:none;border-top:1px solid #e5e5ea;margin:20px 0}
        </style></head><body>\n\(bodyParts.joined(separator: "\n"))\n</body></html>
        """
    }

    public func exportRTF(_ note: Note) throws -> Data {
        #if canImport(AppKit)
        let attributed = makeAttributedString(from: note)
        return try attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        #else
        throw ImportExportError.unsupportedFormat("rtf")
        #endif
    }

    public func exportPDF(_ note: Note) throws -> Data {
        let attributed = makeAttributedString(from: note), pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let printableRect = mediaBox.insetBy(dx: 54, dy: 54)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let cgContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw ImportExportError.pdfRenderFailed }
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        var currentRange = CFRange(location: 0, length: 0)
        repeat {
            cgContext.beginPDFPage(nil)
            let path = CGMutablePath(); path.addRect(printableRect)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil); CTFrameDraw(frame, cgContext)
            let visible = CTFrameGetVisibleStringRange(frame); currentRange.location += visible.length; cgContext.endPDFPage()
            if visible.length == 0 { break }
        } while currentRange.location < attributed.length
        cgContext.closePDF()
        return pdfData as Data
    }

    @discardableResult
    public func exportFolder(_ folder: Folder, notes: [Note], to directoryURL: URL) throws -> [URL] {
        let targetDir = directoryURL.appendingPathComponent(sanitizeFilename(folder.name), isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        return try writeMarkdownNotes(notes, in: targetDir)
    }

    public func exportLibraryMarkdown(notes: [Note], folders: [Folder], to directoryURL: URL) throws -> [URL] {
        let notesByFolder = Dictionary(grouping: notes.filter { !$0.isDeleted && !$0.isLocked }, by: \.folderId)
        let foldersById = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        var included = Set<UUID>()
        for id in notesByFolder.keys {
            var cursor: UUID? = id
            while let current = cursor, let folder = foldersById[current], included.insert(current).inserted { cursor = folder.parentId }
        }
        let children = Dictionary(grouping: folders.filter { included.contains($0.id) }, by: \.parentId), fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var exportedURLs: [URL] = []
        func exportChildren(of parent: UUID?, in dest: URL) throws {
            guard let subfolders = children[parent] else { return }
            var usedNames = Set(try fm.contentsOfDirectory(atPath: dest.path).map { $0.lowercased() })
            for folder in subfolders.sorted(by: { ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString) }) {
                let target = dest.appendingPathComponent(reserveExportName(sanitizeFilename(folder.name), usedNames: &usedNames), isDirectory: true)
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
                if let folderNotes = notesByFolder[folder.id] { exportedURLs += try writeMarkdownNotes(folderNotes, in: target) }
                try exportChildren(of: folder.id, in: target)
            }
        }
        try exportChildren(of: nil, in: directoryURL)
        return exportedURLs
    }

    private func writeMarkdownNotes(_ notes: [Note], in directoryURL: URL) throws -> [URL] {
        var exportedURLs: [URL] = [], usedNames = Set<String>()
        for note in notes where !note.isDeleted {
            let fileURL = directoryURL.appendingPathComponent(reserveExportName(sanitizeFilename(note.title.isEmpty ? "Untitled" : note.title), fileExtension: ".md", usedNames: &usedNames))
            try exportMarkdown(note).write(to: fileURL, atomically: true, encoding: .utf8)
            exportedURLs.append(fileURL)
        }
        return exportedURLs
    }

    private func reserveExportName(_ name: String, fileExtension: String = "", usedNames: inout Set<String>) -> String {
        let base = fileExtension.isEmpty && (name == "." || name == "..") ? "Untitled" : name
        var result = base + fileExtension, suffix = 0
        while !usedNames.insert(result.lowercased()).inserted { suffix += 1; result = "\(base)-\(suffix)\(fileExtension)" }
        return result
    }

    // MARK: - Imports

    public func importFile(at url: URL) throws -> (title: String, document: NoteDocument) {
        let ext = url.pathExtension.lowercased(), fallbackTitle = url.deletingPathExtension().lastPathComponent
        let doc: NoteDocument
        switch ext {
        case "md", "markdown": doc = parseMarkdown(try String(contentsOf: url, encoding: .utf8))
        case "txt", "text": doc = importedPlainText(try String(contentsOf: url, encoding: .utf8))
        #if canImport(AppKit)
        case "rtf": doc = importedPlainText(try NSAttributedString(data: Data(contentsOf: url), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string)
        case "rtfd":
            guard let attr = NSAttributedString(rtfdFileWrapper: try FileWrapper(url: url, options: .immediate), documentAttributes: nil) else { throw ImportExportError.fileReadFailed("Unable to decode RTFD document.") }
            doc = importedPlainText(attr.string)
        case "html", "htm": doc = importedPlainText(try NSAttributedString(data: Data(contentsOf: url), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil).string)
        #endif
        default: throw ImportExportError.unsupportedFormat(ext)
        }
        let title = LinkAndTagParser.analyze(document: doc).title
        return (title == "New Note" ? fallbackTitle : title, doc)
    }

    private func importedPlainText(_ content: String) -> NoteDocument {
        var document = NoteDocument.fromPlainText(content)
        if case .richText(let id, var paragraphs)? = document.segments.first,
           let titleIndex = paragraphs.firstIndex(where: { !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            paragraphs[titleIndex].style = .title
            document.segments[0] = .richText(id: id, paragraphs: paragraphs)
        }
        return document
    }

    public func importDirectory(at rootURL: URL, into repository: NoteRepository, parentFolderId: UUID? = nil) throws -> (foldersCreated: Int, notesImported: Int) {
        let createdFolder = try repository.createFolder(name: rootURL.lastPathComponent, parentId: parentFolderId)
        var foldersCount = 1, notesCount = 0
        let supported: Set<String> = ["md", "markdown", "txt", "text", "rtf", "rtfd", "html", "htm"]
        for item in try FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = item.pathExtension.lowercased()
            if try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true && ext != "rtfd" {
                let sub = try importDirectory(at: item, into: repository, parentFolderId: createdFolder.id)
                foldersCount += sub.foldersCreated; notesCount += sub.notesImported
            } else if supported.contains(ext) {
                let imported = try importFile(at: item)
                _ = try repository.createNote(inFolder: createdFolder.id, title: imported.title, document: imported.document)
                notesCount += 1
            }
        }
        return (foldersCount, notesCount)
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        regex?.firstMatch(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
    private static func isASCIIWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber || c == "_") }

    public static func looksLikeMarkdownOrLaTeX(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (idx, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if t.hasPrefix("```") || t.hasPrefix("~~~") || t == "$$" || (t.hasPrefix("$$") && t.hasSuffix("$$") && t.count > 4)
                || t.hasPrefix(#"\["#) || t.hasPrefix(#"\]"#) || t == "---" || t == "***" || t == "___" || t.hasPrefix("> ")
                || (t.hasPrefix("#") && matches(headingDetectRegex, in: t))
                || ((t.hasPrefix("-") || t.hasPrefix("*") || t.hasPrefix("+")) && matches(checklistDetectRegex, in: t))
                || (lines.count >= 2 && (t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") || (t.first?.isNumber == true && matches(numberedDetectRegex, in: t))))
                || (t.contains("|") && idx + 1 < lines.count && isMarkdownTableSeparator(lines[idx + 1].trimmingCharacters(in: .whitespaces))) {
                return true
            }
        }
        return (text.contains("**") && matches(inlineBoldRegex, in: text)) || (text.contains("~~") && matches(inlineStrikeRegex, in: text))
            || (text.contains("`") && matches(inlineCodeRegex, in: text)) || (text.contains("](") && matches(inlineLinkRegex, in: text))
            || (text.contains(#"\("#) && matches(inlineParenMathRegex, in: text)) || (text.contains("$") && containsInlineLaTeX(text))
            || (text.contains("*") && matches(inlineItalicRegex, in: text))
    }

    private static func containsInlineLaTeX(_ text: String) -> Bool {
        let chars = Array(text); var i = 0
        while i < chars.count {
            if chars[i] == "$" && (i == 0 || chars[i - 1] != "\\") {
                if i + 1 < chars.count && chars[i + 1] == "$" { i += 2; continue }
                if let endIdx = findClosingInlineDollar(in: chars, startAfterOpen: i + 1) {
                    if !String(chars[(i + 1)..<endIdx]).trimmingCharacters(in: .whitespaces).isEmpty { return true }
                    i = endIdx + 1; continue
                }
            }
            i += 1
        }
        return false
    }

    private static func isMarkdownTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "|").union(.whitespaces))
        guard !stripped.isEmpty else { return false }
        let cells = stripped.split(separator: "|", omittingEmptySubsequences: false)
        return !cells.isEmpty && cells.allSatisfy {
            let core = $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 2 && core.allSatisfy { $0 == "-" }
        }
    }

    private static func parseMarkdownTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        var cells: [String] = [], current = "", escaped = false
        for ch in trimmed {
            if escaped { current.append(ch); escaped = false }
            else if ch == "\\" { escaped = true }
            else if ch == "|" { cells.append(current.trimmingCharacters(in: .whitespaces)); current = "" }
            else { current.append(ch) }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    public func parseMarkdown(_ markdown: String) -> NoteDocument {
        let rawLines = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var segments: [DocumentSegment] = [], currentParagraphs: [RichParagraph] = []
        var inCodeBlock = false, codeFenceMarker = "```", codeLanguage: String? = nil, codeLines: [String] = []
        var inLatexBlock = false, latexClosingToken = "$$", latexLines: [String] = []

        func flushParagraphs() { if !currentParagraphs.isEmpty { segments.append(.richText(id: UUID(), paragraphs: currentParagraphs)); currentParagraphs = [] } }
        func emitCode() {
            currentParagraphs.append(RichParagraph(style: .monostyled, runs: [TextRun(text: codeLines.joined(separator: "\n"))], codeLanguage: codeLanguage))
            inCodeBlock = false; codeLanguage = nil; codeLines = []
        }
        func emitLatex(_ lines: [String]) {
            let expr = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !expr.isEmpty { flushParagraphs(); segments.append(.latex(id: UUID(), expression: expr)) }
        }

        var lineIdx = 0
        while lineIdx < rawLines.count {
            let line = rawLines[lineIdx], trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCodeBlock {
                if trimmed.hasPrefix(codeFenceMarker) { emitCode() } else { codeLines.append(line) }
                lineIdx += 1; continue
            }
            if inLatexBlock {
                if trimmed == latexClosingToken || trimmed.hasSuffix(latexClosingToken) {
                    if trimmed != latexClosingToken {
                        let prefix = String(trimmed.dropLast(latexClosingToken.count)).trimmingCharacters(in: .whitespaces)
                        if !prefix.isEmpty { latexLines.append(prefix) }
                    }
                    emitLatex(latexLines); inLatexBlock = false; latexLines = []
                } else { latexLines.append(line) }
                lineIdx += 1; continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeBlock = true; codeFenceMarker = trimmed.hasPrefix("```") ? "```" : "~~~"
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLanguage = lang.isEmpty ? nil : lang; codeLines = []; lineIdx += 1; continue
            }
            if let (open, close): (String, String) = trimmed.hasPrefix("$$") ? ("$$", "$$") : (trimmed.hasPrefix(#"\["#) ? (#"\["#, #"\]"#) : nil) {
                let afterOpen = String(trimmed.dropFirst(open.count))
                if afterOpen.hasSuffix(close) && afterOpen.count >= close.count {
                    let expr = String(afterOpen.dropLast(close.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty { flushParagraphs(); segments.append(.latex(id: UUID(), expression: expr)); lineIdx += 1; continue }
                } else {
                    inLatexBlock = true; latexClosingToken = close
                    let first = afterOpen.trimmingCharacters(in: .whitespaces)
                    latexLines = first.isEmpty ? [] : [first]; lineIdx += 1; continue
                }
            }
            if trimmed.contains("|") && lineIdx + 1 < rawLines.count && Self.isMarkdownTableSeparator(rawLines[lineIdx + 1].trimmingCharacters(in: .whitespaces)) {
                var tableRows = [Self.parseMarkdownTableRow(line)]; lineIdx += 2
                while lineIdx < rawLines.count {
                    let rowTrim = rawLines[lineIdx].trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                    tableRows.append(Self.parseMarkdownTableRow(rawLines[lineIdx])); lineIdx += 1
                }
                let maxCols = max(1, tableRows.map(\.count).max() ?? 1)
                flushParagraphs()
                segments.append(.table(id: UUID(), data: TableData(rows: tableRows.map { $0 + Array(repeating: "", count: max(0, maxCols - $0.count)) }, hasHeaderRow: true)))
                continue
            }
            if trimmed.count >= 3 && (trimmed.allSatisfy { $0 == "-" } || trimmed.allSatisfy { $0 == "*" } || trimmed.allSatisfy { $0 == "_" }) {
                flushParagraphs(); segments.append(.divider(id: UUID())); lineIdx += 1; continue
            }

            let indent = min(6, line.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
            let p: RichParagraph
            if let r = trimmed.range(of: #"^(#{1,6})\s+"#, options: .regularExpression) {
                let h = trimmed[r].prefix(while: { $0 == "#" }).count
                p = RichParagraph(style: h == 1 ? .title : (h == 2 ? .heading : .subheading), runs: parseInlineRuns(String(trimmed[r.upperBound...])))
            } else if trimmed.hasPrefix("> ") || trimmed == ">" {
                p = RichParagraph(style: .blockQuote, runs: parseInlineRuns(trimmed.count > 2 ? String(trimmed.dropFirst(2)) : ""), indentLevel: indent)
            } else if let r = trimmed.range(of: #"^[-*+]\s+\[([ xX])\]\s*"#, options: .regularExpression) {
                p = RichParagraph(style: .checklist, runs: parseInlineRuns(String(trimmed[r.upperBound...])), isChecked: trimmed[r].contains("[x]") || trimmed[r].contains("[X]"), indentLevel: indent)
            } else if trimmed.hasPrefix("-- ") {
                p = RichParagraph(style: .dashedList, runs: parseInlineRuns(String(trimmed.dropFirst(3))), indentLevel: indent)
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                p = RichParagraph(style: .bulletList, runs: parseInlineRuns(String(trimmed.dropFirst(2))), indentLevel: indent)
            } else if let r = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                p = RichParagraph(style: .numberedList, runs: parseInlineRuns(String(trimmed[r.upperBound...])), indentLevel: indent)
            } else {
                p = RichParagraph(style: .body, runs: parseInlineRuns(indent > 0 ? trimmed : line), indentLevel: indent)
            }
            currentParagraphs.append(p); lineIdx += 1
        }
        if inCodeBlock && !codeLines.isEmpty { emitCode() }
        if inLatexBlock && !latexLines.isEmpty { emitLatex(latexLines) }
        flushParagraphs()
        return segments.isEmpty ? .empty() : NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    // MARK: - Private Inline Markdown & LaTeX Parser

    public func parseInlineRuns(_ text: String) -> [TextRun] {
        guard !text.isEmpty else { return [TextRun(text: "")] }
        let runs = Self.parseInlineSegment(Array(text), start: 0, end: text.count, bold: false, italic: false, strike: false, highlight: nil)
        return runs.isEmpty ? [TextRun(text: "")] : runs
    }

    private static func parseInlineSegment(
        _ chars: [Character], start: Int, end: Int, bold: Bool, italic: Bool, strike: Bool, highlight: HighlightColor?
    ) -> [TextRun] {
        var runs: [TextRun] = [], buffer = "", i = start
        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            runs.append(TextRun(text: buffer, isBold: bold, isItalic: italic, isStrikethrough: strike, highlight: highlight)); buffer = ""
        }
        func tryWrapped(_ delim: [Character], b: Bool = bold, it: Bool = italic, s: Bool = strike, hl: HighlightColor? = highlight) -> Bool {
            let n = delim.count
            guard i + n <= end, (0..<n).allSatisfy({ chars[i + $0] == delim[$0] }),
                  let closeIdx = findSequence(delim, in: chars, from: i + n, end: end), closeIdx > i + n else { return false }
            flushBuffer()
            runs.append(contentsOf: parseInlineSegment(chars, start: i + n, end: closeIdx, bold: b, italic: it, strike: s, highlight: hl))
            i = closeIdx + n; return true
        }
        while i < end {
            let ch = chars[i]
            if ch == "\\" && i + 1 < end {
                if chars[i + 1] == "(", let closeIdx = findSequence(["\\", ")"], in: chars, from: i + 2, end: end) {
                    let expr = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty { flushBuffer(); runs.append(TextRun(text: expr, latexExpression: expr)); i = closeIdx + 2; continue }
                }
                if "*_`~[]()\\$#".contains(chars[i + 1]) { buffer.append(chars[i + 1]); i += 2; continue }
            }
            if ch == "`" {
                var ticks = 1; while i + ticks < end && chars[i + ticks] == "`" { ticks += 1 }
                if let closeIdx = findSequence(Array(repeating: Character("`"), count: ticks), in: chars, from: i + ticks, end: end) {
                    let codeText = String(chars[(i + ticks)..<closeIdx])
                    if !codeText.isEmpty { flushBuffer(); runs.append(TextRun(text: codeText, isInlineCode: true)); i = closeIdx + ticks; continue }
                }
            }
            if ch == "$" && (i + 1 >= end || chars[i + 1] != "$"),
               let closeIdx = findClosingInlineDollar(in: chars, startAfterOpen: i + 1, end: end) {
                let expr = String(chars[(i + 1)..<closeIdx]).trimmingCharacters(in: .whitespaces)
                if !expr.isEmpty { flushBuffer(); runs.append(TextRun(text: expr, latexExpression: expr)); i = closeIdx + 1; continue }
            }
            if ch == "[" || (ch == "!" && i + 1 < end && chars[i + 1] == "[") {
                let bStart = ch == "!" ? i + 1 : i
                if !(bStart + 1 < end && chars[bStart + 1] == "["),
                   let closeB = findSequence(["]"], in: chars, from: bStart + 1, end: end),
                   closeB + 1 < end && chars[closeB + 1] == "(",
                   let closeP = findSequence([")"], in: chars, from: closeB + 2, end: end) {
                    let label = String(chars[(bStart + 1)..<closeB]), rawURL = String(chars[(closeB + 2)..<closeP]).trimmingCharacters(in: .whitespaces)
                    if !rawURL.isEmpty {
                        flushBuffer()
                        runs.append(TextRun(text: label.isEmpty ? rawURL : label, isBold: bold, isItalic: italic, isStrikethrough: strike, highlight: highlight, link: .url(rawURL)))
                        i = closeP + 1; continue
                    }
                }
            }
            if (ch == "*" || ch == "_") && (tryWrapped([ch, ch, ch], b: true, it: true) || tryWrapped([ch, ch], b: true)) { continue }
            if (ch == "~" && tryWrapped(["~", "~"], s: true)) || (ch == "=" && tryWrapped(["=", "="], hl: .orange)) { continue }
            if (ch == "*" || ch == "_") && !(i > start && isASCIIWord(chars[i - 1])) && i + 1 < end && !chars[i + 1].isWhitespace && chars[i + 1] != ch,
               let closeIdx = findSingleItalicClose(delim: ch, in: chars, from: i + 1, end: end),
               !(closeIdx + 1 < end && isASCIIWord(chars[closeIdx + 1])) {
                flushBuffer()
                runs.append(contentsOf: parseInlineSegment(chars, start: i + 1, end: closeIdx, bold: bold, italic: true, strike: strike, highlight: highlight))
                i = closeIdx + 1; continue
            }
            buffer.append(ch); i += 1
        }
        flushBuffer(); return runs
    }

    private static func findClosingInlineDollar(in chars: [Character], startAfterOpen: Int, end: Int? = nil) -> Int? {
        let limit = end ?? chars.count
        guard startAfterOpen < limit, !chars[startAfterOpen].isWhitespace, chars[startAfterOpen] != "\n" else { return nil }
        var j = startAfterOpen
        while j < limit {
            let c = chars[j]
            if c == "\n" { return nil }
            if c == "\\" { j += 2; continue }
            if c == "$" { return (j > startAfterOpen && !chars[j - 1].isWhitespace && !(j + 1 < limit && isASCIIWord(chars[j + 1]))) ? j : nil }
            j += 1
        }
        return nil
    }
    private static func findSequence(_ needle: [Character], in chars: [Character], from: Int, end: Int) -> Int? {
        let n = needle.count
        guard n > 0, from + n <= end else { return nil }
        var j = from
        while j + n <= end {
            if needle[0] != "\\" && chars[j] == "\\" { j += 2; continue }
            if (0..<n).allSatisfy({ chars[j + $0] == needle[$0] }) { return j }
            j += 1
        }
        return nil
    }
    private static func findSingleItalicClose(delim: Character, in chars: [Character], from: Int, end: Int) -> Int? {
        var j = from
        while j < end {
            if chars[j] == "\\" { j += 2; continue }
            if chars[j] == delim {
                if j + 1 < end && chars[j + 1] == delim { j += 2; continue }
                if j > from && !chars[j - 1].isWhitespace {
                    if delim == "_" && j + 1 < end && (chars[j + 1].isLetter || chars[j + 1].isNumber) { j += 1; continue }
                    return j
                }
            }
            j += 1
        }
        return nil
    }

    func renderMarkdownRuns(_ runs: [TextRun]) -> String {
        runs.map { run in
            if let latex = run.latexExpression, !latex.isEmpty { return "$\(latex)$" }
            var v = run.text
            if run.isInlineCode { v = "`\(v)`" }; if run.isBold { v = "**\(v)**" }
            if run.isItalic { v = "*\(v)*" }; if run.isStrikethrough { v = "~~\(v)~~" }
            if case .url(let url)? = run.link { v = "[\(run.text)](\(url))" }
            else if case .note(_, let title)? = run.link { v = "[[\(title)]]" }
            return v
        }.joined()
    }

    private func renderHTMLRuns(_ runs: [TextRun]) -> String {
        runs.map { run in
            if let latex = run.latexExpression, !latex.isEmpty { return "<span class=\"math-inline\">$\(escapeHTML(latex))$</span>" }
            var v = escapeHTML(run.text)
            if run.isInlineCode { v = "<code>\(v)</code>" }; if run.isBold { v = "<strong>\(v)</strong>" }
            if run.isItalic { v = "<em>\(v)</em>" }; if run.isUnderline { v = "<u>\(v)</u>" }
            if run.isStrikethrough { v = "<s>\(v)</s>" }
            if let hl = run.highlight { v = "<mark style=\"background:\(hl.backgroundHex);color:\(hl.hex)\">\(v)</mark>" }
            if case .url(let url)? = run.link { v = "<a href=\"\(escapeHTML(url))\">\(v)</a>" }
            return v
        }.joined()
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func makeAttributedString(from note: Note) -> NSAttributedString {
        let result = NSMutableAttributedString()
        #if canImport(AppKit)
        let ink = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let defaultAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: ink]
        #else
        let defaultAttrs: [NSAttributedString.Key: Any] = [:]
        #endif
        func append(_ s: String, attrs: [NSAttributedString.Key: Any]? = nil) { result.append(NSAttributedString(string: s, attributes: attrs ?? defaultAttrs)) }
        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for p in paragraphs {
                    let prefix: String = switch p.style {
                    case .checklist: p.isChecked ? "☑ " : "☐ "
                    case .bulletList: "• "; case .dashedList: "- "; case .blockQuote: "│ "; default: ""
                    }
                    #if canImport(AppKit)
                    let font: NSFont = switch p.style {
                    case .title: .systemFont(ofSize: 22, weight: .bold); case .heading: .systemFont(ofSize: 17, weight: .semibold)
                    case .subheading: .systemFont(ofSize: 15, weight: .semibold); case .monostyled: .monospacedSystemFont(ofSize: 12, weight: .regular)
                    default: .systemFont(ofSize: 13, weight: .regular)
                    }
                    append(prefix + p.plainText + "\n", attrs: [.font: font, .foregroundColor: ink])
                    #else
                    result.append(NSAttributedString(string: prefix + p.plainText + "\n"))
                    #endif
                }
            case .table(_, let data): append(data.plainText + "\n")
            case .audio(_, _, _, let transcript): if let transcript, !transcript.isEmpty { append(transcript + "\n") }
            case .bookmark(_, let url, let title, _): append("\(title ?? url) (\(url))\n")
            case .divider: append("────────────────────\n")
            case .latex(_, let expr): append("\(expr)\n")
            case .drawioDiagram(_, _, let caption):
                append("[Aexus Pad: \((caption?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Aexus Pad Diagram")]\n")
            case .attachment, .sketch, .database: break
            }
        }
        if result.length == 0 { append(note.title) }
        return result
    }

    private func sanitizeFilename(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(80))
    }
}
