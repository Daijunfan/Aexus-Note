import Foundation
import CoreGraphics
#if canImport(AppKit)
import AppKit
#endif

/// Errors thrown during import or export operations.
public enum ImportExportError: Error, LocalizedError, Sendable {
    case unsupportedFormat(String)
    case encodingFailed
    case pdfRenderFailed
    case fileReadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): return "Unsupported file format: \(ext)"
        case .encodingFailed: return "Failed to encode note content."
        case .pdfRenderFailed: return "Failed to generate PDF output."
        case .fileReadFailed(let msg): return "Failed to read file: \(msg)"
        }
    }
}

/// Imports and exports notes in Markdown, HTML, RTF, Plain Text, and vector PDF formats.
public final class ImportExportService: Sendable {
    // Pre-compiled static regular expressions avoiding repeated ICU regex compilation on every ⌘V paste or Markdown import
    private static let headingDetectRegex = try? NSRegularExpression(pattern: #"^#{1,6}\s+\S"#)
    private static let checklistDetectRegex = try? NSRegularExpression(pattern: #"^[-*+]\s+\[[ xX]\]\s+"#)
    private static let numberedDetectRegex = try? NSRegularExpression(pattern: #"^\d+\.\s+\S"#)
    private static let inlineBoldRegex = try? NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#)
    private static let inlineStrikeRegex = try? NSRegularExpression(pattern: #"~~[^~\n]+~~"#)
    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let inlineLinkRegex = try? NSRegularExpression(pattern: #"\[[^\]\n]+\]\(https?://[^\s)\n]+\)"#)
    private static let inlineParenMathRegex = try? NSRegularExpression(pattern: #"\\\([^\n]+\\\)"#)
    private static let inlineItalicRegex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_*])\*[^\s*\n](?:[^*\n]*[^\s*\n])?\*(?![A-Za-z0-9_*])"#)

    public init() {}

    // MARK: - Exports

    public func exportPlainText(_ note: Note) -> String {
        let rendered = LinkAndTagParser.renderPlainText(from: note.document)
        if rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return note.title
        }
        return rendered
    }

    public func exportMarkdown(_ note: Note) -> String {
        var lines: [String] = []
        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                var numberedIndex = 1
                for paragraph in paragraphs {
                    let indent = String(repeating: "  ", count: max(0, paragraph.indentLevel))
                    let text = renderMarkdownRuns(paragraph.runs)
                    switch paragraph.style {
                    case .title:
                        lines.append("# \(text)")
                        numberedIndex = 1
                    case .heading:
                        lines.append("## \(text)")
                        numberedIndex = 1
                    case .subheading:
                        lines.append("### \(text)")
                        numberedIndex = 1
                    case .body:
                        lines.append("\(indent)\(text)")
                        numberedIndex = 1
                    case .monostyled:
                        let lang = paragraph.codeLanguage ?? ""
                        lines.append("```\(lang)\n\(paragraph.plainText)\n```")
                        numberedIndex = 1
                    case .blockQuote:
                        lines.append("\(indent)> \(text)")
                        numberedIndex = 1
                    case .checklist:
                        let mark = paragraph.isChecked ? "x" : " "
                        lines.append("\(indent)- [\(mark)] \(text)")
                        numberedIndex = 1
                    case .bulletList:
                        lines.append("\(indent)- \(text)")
                        numberedIndex = 1
                    case .dashedList:
                        lines.append("\(indent)- \(text)")
                        numberedIndex = 1
                    case .numberedList:
                        lines.append("\(indent)\(numberedIndex). \(text)")
                        numberedIndex += 1
                    }
                }
            case .table(_, let data):
                if !data.rows.isEmpty {
                    let colCount = data.columnCount
                    for (idx, row) in data.rows.enumerated() {
                        let padded = row + Array(repeating: "", count: max(0, colCount - row.count))
                        lines.append("| " + padded.joined(separator: " | ") + " |")
                        if idx == 0 {
                            lines.append("| " + Array(repeating: "---", count: max(1, colCount)).joined(separator: " | ") + " |")
                        }
                    }
                }
            case .attachment(_, let attachmentId, _):
                lines.append("![Attachment](\(attachmentId.uuidString))")
            case .sketch:
                lines.append("_[Inline Sketch]_")
            case .audio(_, _, let duration, let transcript):
                let secs = Int(duration.rounded())
                if let transcript, !transcript.isEmpty {
                    lines.append("_[Audio Recording (\(secs)s)]: \(transcript)_")
                } else {
                    lines.append("_[Audio Recording (\(secs)s)]_")
                }
            case .bookmark(_, let url, let title, _):
                lines.append("[\(title ?? url)](\(url))")
            case .divider:
                lines.append("---")
            case .database(_, let databaseId, let preferredViewType):
                let viewLabel = preferredViewType?.displayName ?? "Default"
                lines.append("_[Embedded Database (\(viewLabel)): \(databaseId.uuidString)]_")
            case .drawioDiagram(_, let diagramId, let caption):
                let label = caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Draw.io Diagram"
                lines.append("_[Embedded Draw.io Diagram (\(label)): \(diagramId.uuidString)]_")
            case .latex(_, let expression):
                lines.append("$$\n\(expression)\n$$")
            }
        }
        return lines.joined(separator: "\n")
    }

    public func exportHTML(_ note: Note) -> String {
        var bodyParts: [String] = []
        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for paragraph in paragraphs {
                    let inner = renderHTMLRuns(paragraph.runs)
                    let indentPx = max(0, paragraph.indentLevel) * 20
                    let indentStyle = indentPx > 0 ? " style=\"margin-left:\(indentPx)px\"" : ""
                    switch paragraph.style {
                    case .title:
                        bodyParts.append("<h1\(indentStyle)>\(inner)</h1>")
                    case .heading:
                        bodyParts.append("<h2\(indentStyle)>\(inner)</h2>")
                    case .subheading:
                        bodyParts.append("<h3\(indentStyle)>\(inner)</h3>")
                    case .body:
                        bodyParts.append("<p\(indentStyle)>\(inner.isEmpty ? "&nbsp;" : inner)</p>")
                    case .monostyled:
                        bodyParts.append("<pre\(indentStyle)><code>\(escapeHTML(paragraph.plainText))</code></pre>")
                    case .blockQuote:
                        bodyParts.append("<blockquote\(indentStyle)>\(inner)</blockquote>")
                    case .checklist:
                        let checkedAttr = paragraph.isChecked ? " checked" : ""
                        let strikeClass = paragraph.isChecked ? " class=\"checked\"" : ""
                        bodyParts.append("<div class=\"checklist\"\(indentStyle)><input type=\"checkbox\" disabled\(checkedAttr)> <span\(strikeClass)>\(inner)</span></div>")
                    case .bulletList, .dashedList:
                        bodyParts.append("<ul\(indentStyle)><li>\(inner)</li></ul>")
                    case .numberedList:
                        bodyParts.append("<ol\(indentStyle)><li>\(inner)</li></ol>")
                    }
                }
            case .table(_, let data):
                var tableHTML = "<table>"
                for (rIdx, row) in data.rows.enumerated() {
                    tableHTML += "<tr>"
                    let cellTag = (rIdx == 0 && data.hasHeaderRow) ? "th" : "td"
                    for cell in row {
                        tableHTML += "<\(cellTag)>\(escapeHTML(cell))</\(cellTag)>"
                    }
                    tableHTML += "</tr>"
                }
                tableHTML += "</table>"
                bodyParts.append(tableHTML)
            case .attachment(_, let attachmentId, _):
                bodyParts.append("<p class=\"attachment\">Attachment: \(attachmentId.uuidString)</p>")
            case .sketch:
                bodyParts.append("<p class=\"attachment\">[Sketch]</p>")
            case .audio(_, _, let duration, let transcript):
                let noteText = transcript ?? "Audio Recording (\(Int(duration.rounded()))s)"
                bodyParts.append("<p class=\"attachment\">\(escapeHTML(noteText))</p>")
            case .bookmark(_, let url, let title, let desc):
                let descHTML = desc.map { "<div class=\"bookmark-desc\">\(escapeHTML($0))</div>" } ?? ""
                bodyParts.append("<div class=\"bookmark\"><a href=\"\(escapeHTML(url))\">\(escapeHTML(title ?? url))</a>\(descHTML)</div>")
            case .divider:
                bodyParts.append("<hr>")
            case .database(_, let databaseId, let preferredViewType):
                let viewLabel = preferredViewType?.displayName ?? "Default"
                bodyParts.append("<div class=\"embedded-database\" data-database-id=\"\(escapeHTML(databaseId.uuidString))\">[Embedded Database: \(escapeHTML(viewLabel))]</div>")
            case .drawioDiagram(_, let diagramId, let caption):
                let label = caption.flatMap { $0.isEmpty ? nil : $0 } ?? "Draw.io Diagram"
                bodyParts.append("<div class=\"embedded-drawio\" data-diagram-id=\"\(escapeHTML(diagramId.uuidString))\">[Embedded Draw.io: \(escapeHTML(label))]</div>")
            case .latex(_, let expression):
                bodyParts.append("<div class=\"math-block\">$$\(escapeHTML(expression))$$</div>")
            }
        }

        let escapedTitle = escapeHTML(note.title)
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>\(escapedTitle)</title>
        <style>
        body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; max-width: 740px; margin: 40px auto; padding: 0 24px; color: #1c1c1e; line-height: 1.6; }
        h1 { font-size: 28px; margin-bottom: 12px; }
        h2 { font-size: 21px; margin-top: 22px; }
        h3 { font-size: 17px; margin-top: 16px; }
        pre { background: #f4f4f6; padding: 12px 14px; border-radius: 8px; overflow-x: auto; font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
        code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; background: #f0f0f2; padding: 1px 4px; border-radius: 4px; }
        blockquote { border-left: 3px solid #e5a900; padding-left: 12px; color: #555; margin-left: 0; }
        table { border-collapse: collapse; width: 100%; margin: 14px 0; }
        th, td { border: 1px solid #d1d1d6; padding: 8px 10px; text-align: left; }
        th { background: #fbf5db; }
        .checked { text-decoration: line-through; color: #8e8e93; }
        hr { border: none; border-top: 1px solid #e5e5ea; margin: 20px 0; }
        </style>
        </head>
        <body>
        \(bodyParts.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    public func exportRTF(_ note: Note) throws -> Data {
        #if canImport(AppKit)
        let attributed = makeAttributedString(from: note)
        return try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        #else
        throw ImportExportError.unsupportedFormat("rtf")
        #endif
    }

    public func exportPDF(_ note: Note) throws -> Data {
        let attributed = makeAttributedString(from: note)
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
        let margin: CGFloat = 54
        let printableRect = pageRect.insetBy(dx: margin, dy: margin)

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else {
            throw ImportExportError.pdfRenderFailed
        }
        var mediaBox = pageRect
        guard let cgContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ImportExportError.pdfRenderFailed
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        var currentRange = CFRange(location: 0, length: 0)

        repeat {
            cgContext.beginPDFPage(nil)
            let path = CGMutablePath()
            path.addRect(printableRect)
            let frame = CTFramesetterCreateFrame(framesetter, currentRange, path, nil)
            CTFrameDraw(frame, cgContext)
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            currentRange.location += visibleRange.length
            cgContext.endPDFPage()
            if visibleRange.length == 0 {
                break
            }
        } while currentRange.location < attributed.length

        cgContext.closePDF()
        return pdfData as Data
    }

    /// Exports Markdown into `directoryURL/<FolderName>/`, disambiguating duplicate filenames.
    @discardableResult
    public func exportFolder(_ folder: Folder, notes: [Note], to directoryURL: URL) throws -> [URL] {
        let folderName = sanitizeFilename(folder.name)
        let targetDir = directoryURL.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        return try writeMarkdownNotes(notes, in: targetDir)
    }

    /// Exports active, unlocked notes while keeping their folder ancestry and existing output files.
    public func exportLibraryMarkdown(notes: [Note], folders: [Folder], to directoryURL: URL) throws -> [URL] {
        let notesByFolder = Dictionary(grouping: notes.filter { !$0.isDeleted && !$0.isLocked }, by: \.folderId)
        let foldersById = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        var included = Set<UUID>()
        for id in notesByFolder.keys {
            var cursor: UUID? = id
            while let current = cursor, let folder = foldersById[current], included.insert(current).inserted {
                cursor = folder.parentId
            }
        }
        let children = Dictionary(grouping: folders.filter { included.contains($0.id) }, by: \.parentId)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        var exportedURLs: [URL] = []
        func exportChildren(of parent: UUID?, in destination: URL) throws {
            guard let subfolders = children[parent] else { return }
            var usedNames = Set(try fileManager.contentsOfDirectory(atPath: destination.path).map { $0.lowercased() })
            for folder in subfolders.sorted(by: {
                ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString)
            }) {
                let name = reserveExportName(sanitizeFilename(folder.name), usedNames: &usedNames)
                let target = destination.appendingPathComponent(name, isDirectory: true)
                try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
                if let notes = notesByFolder[folder.id] {
                    exportedURLs += try writeMarkdownNotes(notes, in: target)
                }
                try exportChildren(of: folder.id, in: target)
            }
        }
        try exportChildren(of: nil, in: directoryURL)
        return exportedURLs
    }

    private func writeMarkdownNotes(_ notes: [Note], in directoryURL: URL) throws -> [URL] {
        var exportedURLs: [URL] = []
        var usedNames = Set<String>()
        for note in notes where !note.isDeleted {
            let baseName = sanitizeFilename(note.title.isEmpty ? "Untitled" : note.title)
            let fileName = reserveExportName(baseName, fileExtension: ".md", usedNames: &usedNames)
            let fileURL = directoryURL.appendingPathComponent(fileName)
            let markdown = exportMarkdown(note)
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            exportedURLs.append(fileURL)
        }
        return exportedURLs
    }

    private func reserveExportName(_ name: String, fileExtension: String = "", usedNames: inout Set<String>) -> String {
        let base = fileExtension.isEmpty && (name == "." || name == "..") ? "Untitled" : name
        var result = base + fileExtension
        var suffix = 0
        while !usedNames.insert(result.lowercased()).inserted {
            suffix += 1
            result = "\(base)-\(suffix)\(fileExtension)"
        }
        return result
    }

    // MARK: - Imports

    public func importFile(at url: URL) throws -> (title: String, document: NoteDocument) {
        let ext = url.pathExtension.lowercased()
        let fallbackTitle = url.deletingPathExtension().lastPathComponent

        switch ext {
        case "md", "markdown":
            let content = try String(contentsOf: url, encoding: .utf8)
            let doc = parseMarkdown(content)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)

        case "txt", "text":
            let content = try String(contentsOf: url, encoding: .utf8)
            let doc = importedPlainText(content)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)

        case "rtf":
            #if canImport(AppKit)
            let data = try Data(contentsOf: url)
            let attributed = try NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            )
            let doc = importedPlainText(attributed.string)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)
            #else
            throw ImportExportError.unsupportedFormat(ext)
            #endif

        case "rtfd":
            #if canImport(AppKit)
            let wrapper = try FileWrapper(url: url, options: .immediate)
            guard let attributed = NSAttributedString(
                rtfdFileWrapper: wrapper,
                documentAttributes: nil
            ) else {
                throw ImportExportError.fileReadFailed("Unable to decode RTFD document.")
            }
            let doc = importedPlainText(attributed.string)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)
            #else
            throw ImportExportError.unsupportedFormat(ext)
            #endif

        case "html", "htm":
            #if canImport(AppKit)
            let data = try Data(contentsOf: url)
            let attributed = try NSAttributedString(
                data: data,
                options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ],
                documentAttributes: nil
            )
            let doc = importedPlainText(attributed.string)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)
            #else
            throw ImportExportError.unsupportedFormat(ext)
            #endif

        default:
            throw ImportExportError.unsupportedFormat(ext)
        }
    }

    private func importedPlainText(_ content: String) -> NoteDocument {
        var document = NoteDocument.fromPlainText(content)
        if case .richText(let id, var paragraphs)? = document.segments.first,
           let titleIndex = paragraphs.firstIndex(where: {
               !$0.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
           }) {
            paragraphs[titleIndex].style = .title
            document.segments[0] = .richText(id: id, paragraphs: paragraphs)
        }
        return document
    }

    /// Recursively imports a directory of `.md`/`.txt`/`.rtf`/`.rtfd`/`.html` files into folders & notes.
    public func importDirectory(
        at rootURL: URL,
        into repository: NoteRepository,
        parentFolderId: UUID? = nil
    ) throws -> (foldersCreated: Int, notesImported: Int) {
        let folderName = rootURL.lastPathComponent
        let createdFolder = try repository.createFolder(name: folderName, parentId: parentFolderId)
        var foldersCount = 1
        var notesCount = 0

        let items = try FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let supportedExtensions: Set<String> = ["md", "markdown", "txt", "text", "rtf", "rtfd", "html", "htm"]
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try item.resourceValues(forKeys: [.isDirectoryKey])
            let ext = item.pathExtension.lowercased()
            if values.isDirectory == true && ext != "rtfd" {
                let sub = try importDirectory(at: item, into: repository, parentFolderId: createdFolder.id)
                foldersCount += sub.foldersCreated
                notesCount += sub.notesImported
            } else if supportedExtensions.contains(ext) {
                let imported = try importFile(at: item)
                _ = try repository.createNote(
                    inFolder: createdFolder.id,
                    title: imported.title,
                    document: imported.document
                )
                notesCount += 1
            }
        }
        return (foldersCount, notesCount)
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let ns = text as NSString
        return regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) != nil
    }

    /// Heuristic check deciding whether pasted clipboard text contains Markdown structure or LaTeX math
    /// that should be parsed and rendered into rich blocks/runs on standard `⌘V` paste.
    public static func looksLikeMarkdownOrLaTeX(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        // Block-level Markdown / LaTeX markers
        var inTableCandidate = false
        for (idx, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if t.hasPrefix("```") || t.hasPrefix("~~~") { return true }
            if t == "$$" || (t.hasPrefix("$$") && t.hasSuffix("$$") && t.count > 4) { return true }
            if t.hasPrefix(#"\["#) || t.hasPrefix(#"\]"#) { return true }
            if t == "---" || t == "***" || t == "___" { return true }
            if t.hasPrefix("#") && matches(headingDetectRegex, in: t) { return true }
            if (t.hasPrefix("-") || t.hasPrefix("*") || t.hasPrefix("+")) && matches(checklistDetectRegex, in: t) { return true }
            if t.hasPrefix("> ") { return true }
            if lines.count >= 2 && (t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") || (t.first?.isNumber == true && matches(numberedDetectRegex, in: t))) {
                return true
            }
            if t.contains("|") && idx + 1 < lines.count {
                let nextTrim = lines[idx + 1].trimmingCharacters(in: .whitespaces)
                if Self.isMarkdownTableSeparator(nextTrim) {
                    inTableCandidate = true
                }
            }
        }
        if inTableCandidate { return true }

        // Inline Markdown / LaTeX markers with fast character short-circuits
        if text.contains("**") && matches(inlineBoldRegex, in: text) { return true }
        if text.contains("~~") && matches(inlineStrikeRegex, in: text) { return true }
        if text.contains("`") && matches(inlineCodeRegex, in: text) { return true }
        if text.contains("](") && matches(inlineLinkRegex, in: text) { return true }
        if text.contains(#"\("#) && matches(inlineParenMathRegex, in: text) { return true }
        if text.contains("$") && Self.containsInlineLaTeX(text) { return true }
        // Require non-alphanumeric boundary around `*...*` so math like `2*x + 3*y` or `a*b*c` is never mangled into italic
        if text.contains("*") && matches(inlineItalicRegex, in: text) { return true }

        return false
    }

    private static func containsInlineLaTeX(_ text: String) -> Bool {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "$" && (i == 0 || chars[i - 1] != "\\") {
                if i + 1 < chars.count && chars[i + 1] == "$" {
                    i += 2
                    continue
                }
                if let endIdx = Self.findClosingInlineDollar(in: chars, startAfterOpen: i + 1) {
                    let inner = String(chars[(i + 1)..<endIdx]).trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty {
                        return true
                    }
                    i = endIdx + 1
                    continue
                }
            }
            i += 1
        }
        return false
    }

    private static func isMarkdownTableSeparator(_ trimmed: String) -> Bool {
        guard trimmed.contains("-") && trimmed.contains("|") else { return false }
        let stripped = trimmed
            .trimmingCharacters(in: CharacterSet(charactersIn: "|").union(.whitespaces))
        guard !stripped.isEmpty else { return false }
        let cells = stripped.split(separator: "|", omittingEmptySubsequences: false)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard !c.isEmpty else { return false }
            let core = c.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 2 && core.allSatisfy({ $0 == "-" })
        }
    }

    private static func parseMarkdownTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in trimmed {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// Parses full GFM Markdown + inline/block LaTeX into structured `NoteDocument` segments
    /// (headings, inline styles, links, checklists, lists, code fences, GFM tables, quotes, dividers, and LaTeX math).
    public func parseMarkdown(_ markdown: String) -> NoteDocument {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var segments: [DocumentSegment] = []
        var currentParagraphs: [RichParagraph] = []

        var inCodeBlock = false
        var codeFenceMarker = "```"
        var codeLanguage: String?
        var codeLines: [String] = []

        var inLatexBlock = false
        var latexClosingToken = "$$"
        var latexLines: [String] = []

        func flushParagraphs() {
            if !currentParagraphs.isEmpty {
                segments.append(.richText(id: UUID(), paragraphs: currentParagraphs))
                currentParagraphs = []
            }
        }

        var lineIdx = 0
        while lineIdx < rawLines.count {
            let line = rawLines[lineIdx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 1. Inside Fenced Code Block
            if inCodeBlock {
                if trimmed.hasPrefix(codeFenceMarker) {
                    currentParagraphs.append(RichParagraph(
                        style: .monostyled,
                        runs: [TextRun(text: codeLines.joined(separator: "\n"))],
                        codeLanguage: codeLanguage
                    ))
                    inCodeBlock = false
                    codeLanguage = nil
                    codeLines = []
                } else {
                    codeLines.append(line)
                }
                lineIdx += 1
                continue
            }

            // 2. Inside Multi-line Display LaTeX Block ($$ ... $$ or \[ ... \])
            if inLatexBlock {
                if trimmed == latexClosingToken || trimmed.hasSuffix(latexClosingToken) {
                    let prefix = trimmed == latexClosingToken
                        ? ""
                        : String(trimmed.dropLast(latexClosingToken.count)).trimmingCharacters(in: .whitespaces)
                    if !prefix.isEmpty {
                        latexLines.append(prefix)
                    }
                    let expr = latexLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushParagraphs()
                        segments.append(.latex(id: UUID(), expression: expr))
                    }
                    inLatexBlock = false
                    latexLines = []
                } else {
                    latexLines.append(line)
                }
                lineIdx += 1
                continue
            }

            // 3. Start of Fenced Code Block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeBlock = true
                codeFenceMarker = trimmed.hasPrefix("```") ? "```" : "~~~"
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLanguage = lang.isEmpty ? nil : lang
                codeLines = []
                lineIdx += 1
                continue
            }

            // 4. Display LaTeX Block: single-line `$$ ... $$`, `\[ ... \]`, or multi-line start
            if trimmed.hasPrefix("$$") {
                let afterOpen = String(trimmed.dropFirst(2))
                if afterOpen.hasSuffix("$$") && afterOpen.count >= 2 {
                    let expr = String(afterOpen.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushParagraphs()
                        segments.append(.latex(id: UUID(), expression: expr))
                        lineIdx += 1
                        continue
                    }
                } else {
                    inLatexBlock = true
                    latexClosingToken = "$$"
                    latexLines = afterOpen.trimmingCharacters(in: .whitespaces).isEmpty ? [] : [afterOpen.trimmingCharacters(in: .whitespaces)]
                    lineIdx += 1
                    continue
                }
            }
            if trimmed.hasPrefix(#"\["#) {
                let afterOpen = String(trimmed.dropFirst(2))
                if afterOpen.hasSuffix(#"\]"#) && afterOpen.count >= 2 {
                    let expr = String(afterOpen.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !expr.isEmpty {
                        flushParagraphs()
                        segments.append(.latex(id: UUID(), expression: expr))
                        lineIdx += 1
                        continue
                    }
                } else {
                    inLatexBlock = true
                    latexClosingToken = #"\]"#
                    latexLines = afterOpen.trimmingCharacters(in: .whitespaces).isEmpty ? [] : [afterOpen.trimmingCharacters(in: .whitespaces)]
                    lineIdx += 1
                    continue
                }
            }

            // 5. GFM Markdown Table (Header + Separator + Rows)
            if trimmed.contains("|") && lineIdx + 1 < rawLines.count {
                let nextTrim = rawLines[lineIdx + 1].trimmingCharacters(in: .whitespaces)
                if Self.isMarkdownTableSeparator(nextTrim) {
                    var tableRows: [[String]] = [Self.parseMarkdownTableRow(line)]
                    lineIdx += 2 // skip header + separator
                    while lineIdx < rawLines.count {
                        let rowTrim = rawLines[lineIdx].trimmingCharacters(in: .whitespaces)
                        if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                        tableRows.append(Self.parseMarkdownTableRow(rawLines[lineIdx]))
                        lineIdx += 1
                    }
                    let maxCols = max(1, tableRows.map(\.count).max() ?? 1)
                    let normalizedRows = tableRows.map { row in
                        row + Array(repeating: "", count: max(0, maxCols - row.count))
                    }
                    flushParagraphs()
                    segments.append(.table(id: UUID(), data: TableData(rows: normalizedRows, hasHeaderRow: true)))
                    continue
                }
            }

            // 6. Horizontal Divider (---, ***, ___)
            if trimmed.count >= 3 && (trimmed.allSatisfy({ $0 == "-" }) || trimmed.allSatisfy({ $0 == "*" }) || trimmed.allSatisfy({ $0 == "_" })) {
                flushParagraphs()
                segments.append(.divider(id: UUID()))
                lineIdx += 1
                continue
            }

            // 7. Indentation & Block Paragraph Styles
            let indentChars = line.prefix(while: { $0 == " " || $0 == "\t" })
            let indentSpaces = indentChars.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            let indentLevel = min(6, indentSpaces / 2)

            if let hRange = trimmed.range(of: #"^(#{1,6})\s+"#, options: .regularExpression) {
                let hashes = trimmed[hRange].prefix(while: { $0 == "#" }).count
                let body = String(trimmed[hRange.upperBound...])
                let style: ParagraphStyle = hashes == 1 ? .title : (hashes == 2 ? .heading : .subheading)
                currentParagraphs.append(RichParagraph(style: style, runs: parseInlineRuns(body)))
            } else if trimmed.hasPrefix("> ") || trimmed == ">" {
                let body = trimmed.count > 2 ? String(trimmed.dropFirst(2)) : ""
                currentParagraphs.append(RichParagraph(style: .blockQuote, runs: parseInlineRuns(body), indentLevel: indentLevel))
            } else if let checkRange = trimmed.range(of: #"^[-*+]\s+\[([ xX])\]\s*"#, options: .regularExpression) {
                let prefixStr = String(trimmed[checkRange])
                let checked = prefixStr.contains("[x]") || prefixStr.contains("[X]")
                let body = String(trimmed[checkRange.upperBound...])
                currentParagraphs.append(RichParagraph(style: .checklist, runs: parseInlineRuns(body), isChecked: checked, indentLevel: indentLevel))
            } else if trimmed.hasPrefix("-- ") {
                currentParagraphs.append(RichParagraph(style: .dashedList, runs: parseInlineRuns(String(trimmed.dropFirst(3))), indentLevel: indentLevel))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                currentParagraphs.append(RichParagraph(style: .bulletList, runs: parseInlineRuns(String(trimmed.dropFirst(2))), indentLevel: indentLevel))
            } else if let numberedRange = trimmed.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                let body = String(trimmed[numberedRange.upperBound...])
                currentParagraphs.append(RichParagraph(style: .numberedList, runs: parseInlineRuns(body), indentLevel: indentLevel))
            } else {
                let cleanBody = indentLevel > 0 ? trimmed : line
                currentParagraphs.append(RichParagraph(style: .body, runs: parseInlineRuns(cleanBody), indentLevel: indentLevel))
            }

            lineIdx += 1
        }

        if inCodeBlock && !codeLines.isEmpty {
            currentParagraphs.append(RichParagraph(
                style: .monostyled,
                runs: [TextRun(text: codeLines.joined(separator: "\n"))],
                codeLanguage: codeLanguage
            ))
        }
        if inLatexBlock && !latexLines.isEmpty {
            let expr = latexLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !expr.isEmpty {
                flushParagraphs()
                segments.append(.latex(id: UUID(), expression: expr))
            }
        }
        flushParagraphs()

        if segments.isEmpty {
            return .empty()
        }
        return NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    // MARK: - Private Inline Markdown & LaTeX Parser

    /// Parses inline Markdown (`**bold**`, `*italic*`, `***both***`, `` `code` ``, `~~strike~~`, `==highlight==`,
    /// `[label](url)`) and inline LaTeX (`$...$`, `\(...\)`) into rich `TextRun` spans.
    public func parseInlineRuns(_ text: String) -> [TextRun] {
        guard !text.isEmpty else { return [TextRun(text: "")] }
        let chars = Array(text)
        let runs = Self.parseInlineSegment(chars, start: 0, end: chars.count, bold: false, italic: false, strike: false, highlight: nil)
        return runs.isEmpty ? [TextRun(text: "")] : runs
    }

    private static func parseInlineSegment(
        _ chars: [Character],
        start: Int,
        end: Int,
        bold: Bool,
        italic: Bool,
        strike: Bool,
        highlight: HighlightColor?
    ) -> [TextRun] {
        var runs: [TextRun] = []
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            runs.append(TextRun(
                text: buffer,
                isBold: bold,
                isItalic: italic,
                isStrikethrough: strike,
                highlight: highlight
            ))
            buffer = ""
        }

        var i = start
        while i < end {
            let ch = chars[i]

            // 1. Backslash escape or inline `\(...\)` LaTeX
            if ch == "\\" && i + 1 < end {
                if chars[i + 1] == "(" {
                    if let closeIdx = findSequence(["\\", ")"], in: chars, from: i + 2, end: end) {
                        let expr = String(chars[(i + 2)..<closeIdx]).trimmingCharacters(in: .whitespaces)
                        if !expr.isEmpty {
                            flushBuffer()
                            runs.append(TextRun(text: expr, latexExpression: expr))
                            i = closeIdx + 2
                            continue
                        }
                    }
                }
                let next = chars[i + 1]
                if "*_`~[]()\\$#".contains(next) {
                    buffer.append(next)
                    i += 2
                    continue
                }
            }

            // 2. Inline code: `` `...` ``
            if ch == "`" {
                var tickCount = 1
                while i + tickCount < end && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                let needle = Array(repeating: Character("`"), count: tickCount)
                if let closeIdx = findSequence(needle, in: chars, from: i + tickCount, end: end) {
                    let codeText = String(chars[(i + tickCount)..<closeIdx])
                    if !codeText.isEmpty {
                        flushBuffer()
                        runs.append(TextRun(text: codeText, isInlineCode: true))
                        i = closeIdx + tickCount
                        continue
                    }
                }
            }

            // 3. Inline LaTeX: `$...$` (ignores `$$` and currency like `$100 `)
            if ch == "$" && (i + 1 >= end || chars[i + 1] != "$") {
                if let closeIdx = findClosingInlineDollar(in: chars, startAfterOpen: i + 1, end: end) {
                    let expr = String(chars[(i + 1)..<closeIdx]).trimmingCharacters(in: .whitespaces)
                    if !expr.isEmpty {
                        flushBuffer()
                        runs.append(TextRun(text: expr, latexExpression: expr))
                        i = closeIdx + 1
                        continue
                    }
                }
            }

            // 4. Markdown Link `[label](url)` (and image fallback `![alt](url)`)
            if ch == "[" || (ch == "!" && i + 1 < end && chars[i + 1] == "[") {
                let bracketStart = ch == "!" ? i + 1 : i
                // Avoid eating wiki links `[[Title]]`
                if !(bracketStart + 1 < end && chars[bracketStart + 1] == "[") {
                    if let closeBracket = findChar("]", in: chars, from: bracketStart + 1, end: end),
                       closeBracket + 1 < end && chars[closeBracket + 1] == "(",
                       let closeParen = findChar(")", in: chars, from: closeBracket + 2, end: end) {
                        let label = String(chars[(bracketStart + 1)..<closeBracket])
                        let rawURL = String(chars[(closeBracket + 2)..<closeParen]).trimmingCharacters(in: .whitespaces)
                        if !rawURL.isEmpty {
                            flushBuffer()
                            let display = label.isEmpty ? rawURL : label
                            runs.append(TextRun(
                                text: display,
                                isBold: bold,
                                isItalic: italic,
                                isStrikethrough: strike,
                                highlight: highlight,
                                link: .url(rawURL)
                            ))
                            i = closeParen + 1
                            continue
                        }
                    }
                }
            }

            // 5. Bold + Italic `***...***` or `___...___`
            if i + 2 < end && ((ch == "*" && chars[i + 1] == "*" && chars[i + 2] == "*")
                               || (ch == "_" && chars[i + 1] == "_" && chars[i + 2] == "_")) {
                let delim = [ch, ch, ch]
                if let closeIdx = findSequence(delim, in: chars, from: i + 3, end: end), closeIdx > i + 3 {
                    flushBuffer()
                    runs.append(contentsOf: parseInlineSegment(chars, start: i + 3, end: closeIdx, bold: true, italic: true, strike: strike, highlight: highlight))
                    i = closeIdx + 3
                    continue
                }
            }

            // 6. Bold `**...**` or `__...__`
            if i + 1 < end && ((ch == "*" && chars[i + 1] == "*") || (ch == "_" && chars[i + 1] == "_")) {
                let delim = [ch, ch]
                if let closeIdx = findSequence(delim, in: chars, from: i + 2, end: end), closeIdx > i + 2 {
                    flushBuffer()
                    runs.append(contentsOf: parseInlineSegment(chars, start: i + 2, end: closeIdx, bold: true, italic: italic, strike: strike, highlight: highlight))
                    i = closeIdx + 2
                    continue
                }
            }

            // 7. Strikethrough `~~...~~`
            if i + 1 < end && ch == "~" && chars[i + 1] == "~" {
                if let closeIdx = findSequence(["~", "~"], in: chars, from: i + 2, end: end), closeIdx > i + 2 {
                    flushBuffer()
                    runs.append(contentsOf: parseInlineSegment(chars, start: i + 2, end: closeIdx, bold: bold, italic: italic, strike: true, highlight: highlight))
                    i = closeIdx + 2
                    continue
                }
            }

            // 8. Highlight `==...==`
            if i + 1 < end && ch == "=" && chars[i + 1] == "=" {
                if let closeIdx = findSequence(["=", "="], in: chars, from: i + 2, end: end), closeIdx > i + 2 {
                    flushBuffer()
                    runs.append(contentsOf: parseInlineSegment(chars, start: i + 2, end: closeIdx, bold: bold, italic: italic, strike: strike, highlight: .orange))
                    i = closeIdx + 2
                    continue
                }
            }

            // 9. Italic `*...*` or word-boundary `_..._` (ASCII word boundary so `2*x + 3*y` stays plain while `中文*斜体*文字` works)
            let isASCIIWord: (Character) -> Bool = { c in c.isASCII && (c.isLetter || c.isNumber || c == "_") }
            let hasLeadingWordChar = i > start && isASCIIWord(chars[i - 1])
            if (ch == "*" && !hasLeadingWordChar) || (ch == "_" && !hasLeadingWordChar) {
                if i + 1 < end && !chars[i + 1].isWhitespace && chars[i + 1] != ch {
                    if let closeIdx = findSingleItalicClose(delim: ch, in: chars, from: i + 1, end: end) {
                        let hasTrailingWordChar = (closeIdx + 1 < end) && isASCIIWord(chars[closeIdx + 1])
                        if !hasTrailingWordChar {
                            flushBuffer()
                            runs.append(contentsOf: parseInlineSegment(chars, start: i + 1, end: closeIdx, bold: bold, italic: true, strike: strike, highlight: highlight))
                            i = closeIdx + 1
                            continue
                        }
                    }
                }
            }

            buffer.append(ch)
            i += 1
        }

        flushBuffer()
        return runs
    }

    private static func findClosingInlineDollar(in chars: [Character], startAfterOpen: Int, end: Int? = nil) -> Int? {
        let limit = end ?? chars.count
        guard startAfterOpen < limit else { return nil }
        // Pandoc/KaTeX rule: opening `$` cannot be followed by whitespace
        if chars[startAfterOpen].isWhitespace || chars[startAfterOpen] == "\n" { return nil }
        var j = startAfterOpen
        while j < limit {
            let c = chars[j]
            if c == "\n" { return nil }
            if c == "\\" {
                j += 2
                continue
            }
            if c == "$" {
                // Closing `$` cannot be preceded by whitespace and cannot be followed immediately by an ASCII
                // identifier/digit char (guards both currency `$100` and shell variables like `$PATH:$HOME`),
                // while still allowing CJK prose immediately after `$E=mc^2$是公式`.
                if j > startAfterOpen && !chars[j - 1].isWhitespace {
                    let followedByASCIIIdent: Bool
                    if j + 1 < limit {
                        let next = chars[j + 1]
                        followedByASCIIIdent = next.isASCII && (next.isLetter || next.isNumber || next == "_")
                    } else {
                        followedByASCIIIdent = false
                    }
                    if !followedByASCIIIdent {
                        return j
                    }
                }
                return nil
            }
            j += 1
        }
        return nil
    }

    private static func findSequence(_ needle: [Character], in chars: [Character], from: Int, end: Int) -> Int? {
        let nCount = needle.count
        guard nCount > 0, from + nCount <= end else { return nil }
        var j = from
        while j + nCount <= end {
            if needle[0] != "\\" && chars[j] == "\\" {
                j += 2
                continue
            }
            var matched = true
            for k in 0..<nCount {
                if chars[j + k] != needle[k] {
                    matched = false
                    break
                }
            }
            if matched { return j }
            j += 1
        }
        return nil
    }

    private static func findChar(_ target: Character, in chars: [Character], from: Int, end: Int) -> Int? {
        var j = from
        while j < end {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == target { return j }
            j += 1
        }
        return nil
    }

    private static func findSingleItalicClose(delim: Character, in chars: [Character], from: Int, end: Int) -> Int? {
        var j = from
        while j < end {
            if chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == delim {
                // Don't match doubled delimiter `**` / `__` as single italic closer
                if j + 1 < end && chars[j + 1] == delim {
                    j += 2
                    continue
                }
                if j > from && !chars[j - 1].isWhitespace {
                    if delim == "_" && j + 1 < end && (chars[j + 1].isLetter || chars[j + 1].isNumber) {
                        j += 1
                        continue
                    }
                    return j
                }
            }
            j += 1
        }
        return nil
    }

    func renderMarkdownRuns(_ runs: [TextRun]) -> String {
        runs.map { run in
            if let latex = run.latexExpression, !latex.isEmpty {
                return "$\(latex)$"
            }
            var value = run.text
            if run.isInlineCode { value = "`\(value)`" }
            if run.isBold { value = "**\(value)**" }
            if run.isItalic { value = "*\(value)*" }
            if run.isStrikethrough { value = "~~\(value)~~" }
            if case .url(let url)? = run.link {
                value = "[\(run.text)](\(url))"
            } else if case .note(_, let title)? = run.link {
                value = "[[\(title)]]"
            }
            return value
        }.joined()
    }

    private func renderHTMLRuns(_ runs: [TextRun]) -> String {
        runs.map { run in
            if let latex = run.latexExpression, !latex.isEmpty {
                return "<span class=\"math-inline\">$\(escapeHTML(latex))$</span>"
            }
            var value = escapeHTML(run.text)
            if run.isInlineCode { value = "<code>\(value)</code>" }
            if run.isBold { value = "<strong>\(value)</strong>" }
            if run.isItalic { value = "<em>\(value)</em>" }
            if run.isUnderline { value = "<u>\(value)</u>" }
            if run.isStrikethrough { value = "<s>\(value)</s>" }
            if let hl = run.highlight {
                value = "<mark style=\"background:\(hl.backgroundHex);color:\(hl.hex)\">\(value)</mark>"
            }
            if case .url(let url)? = run.link {
                value = "<a href=\"\(escapeHTML(url))\">\(value)</a>"
            }
            return value
        }.joined()
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func makeAttributedString(from note: Note) -> NSAttributedString {
        let result = NSMutableAttributedString()
        #if canImport(AppKit)
        let titleFont = NSFont.systemFont(ofSize: 22, weight: .bold)
        let headingFont = NSFont.systemFont(ofSize: 17, weight: .semibold)
        let subheadingFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let monoFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        // Explicit fixed dark sRGB ink so PDF/RTF/Print exports remain legible regardless of Dark Mode.
        let fixedDarkInk = NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let defaultAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: fixedDarkInk
        ]
        #else
        let defaultAttrs: [NSAttributedString.Key: Any] = [:]
        #endif

        for segment in note.document.segments {
            switch segment {
            case .richText(_, let paragraphs):
                for paragraph in paragraphs {
                    let prefix: String
                    switch paragraph.style {
                    case .checklist: prefix = paragraph.isChecked ? "☑ " : "☐ "
                    case .bulletList: prefix = "• "
                    case .dashedList: prefix = "- "
                    case .blockQuote: prefix = "│ "
                    default: prefix = ""
                    }
                    let line = prefix + paragraph.plainText + "\n"
                    #if canImport(AppKit)
                    let font: NSFont
                    switch paragraph.style {
                    case .title: font = titleFont
                    case .heading: font = headingFont
                    case .subheading: font = subheadingFont
                    case .monostyled: font = monoFont
                    default: font = bodyFont
                    }
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: fixedDarkInk
                    ]
                    result.append(NSAttributedString(string: line, attributes: attrs))
                    #else
                    result.append(NSAttributedString(string: line))
                    #endif
                }
            case .table(_, let data):
                result.append(NSAttributedString(string: data.plainText + "\n", attributes: defaultAttrs))
            case .audio(_, _, _, let transcript):
                if let transcript, !transcript.isEmpty {
                    result.append(NSAttributedString(string: transcript + "\n", attributes: defaultAttrs))
                }
            case .bookmark(_, let url, let title, _):
                result.append(NSAttributedString(string: "\(title ?? url) (\(url))\n", attributes: defaultAttrs))
            case .divider:
                result.append(NSAttributedString(string: "────────────────────\n", attributes: defaultAttrs))
            case .latex(_, let expression):
                result.append(NSAttributedString(string: "\(expression)\n", attributes: defaultAttrs))
            case .drawioDiagram(_, _, let caption):
                let label = (caption?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Draw.io Diagram"
                result.append(NSAttributedString(string: "[Draw.io: \(label)]\n", attributes: defaultAttrs))
            case .attachment, .sketch, .database:
                break
            }
        }
        if result.length == 0 {
            result.append(NSAttributedString(string: note.title, attributes: defaultAttrs))
        }
        return result
    }

    private func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(80))
    }
}
