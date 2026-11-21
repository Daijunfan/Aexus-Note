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

    /// Bulk-exports all notes in a folder as Markdown files inside `directoryURL/<FolderName>/`.
    @discardableResult
    public func exportFolder(_ folder: Folder, notes: [Note], to directoryURL: URL) throws -> [URL] {
        let folderName = sanitizeFilename(folder.name)
        let targetDir = directoryURL.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        var exportedURLs: [URL] = []
        var usedNames: [String: Int] = [:]

        for note in notes where !note.isDeleted {
            let baseName = sanitizeFilename(note.title.isEmpty ? "Untitled" : note.title)
            let count = usedNames[baseName, default: 0]
            usedNames[baseName] = count + 1
            let fileName = count == 0 ? "\(baseName).md" : "\(baseName)-\(count).md"
            let fileURL = targetDir.appendingPathComponent(fileName)
            let markdown = exportMarkdown(note)
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            exportedURLs.append(fileURL)
        }
        return exportedURLs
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
            let doc = NoteDocument.fromPlainText(content)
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
            let doc = NoteDocument.fromPlainText(attributed.string)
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
            let doc = NoteDocument.fromPlainText(attributed.string)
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
            let doc = NoteDocument.fromPlainText(attributed.string)
            let title = LinkAndTagParser.analyze(document: doc).title
            return (title == "New Note" ? fallbackTitle : title, doc)
            #else
            throw ImportExportError.unsupportedFormat(ext)
            #endif

        default:
            throw ImportExportError.unsupportedFormat(ext)
        }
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

    /// Parses Markdown into structured `NoteDocument` segments (headings, checklists, lists, code fences, quotes, dividers).
    public func parseMarkdown(_ markdown: String) -> NoteDocument {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var segments: [DocumentSegment] = []
        var currentParagraphs: [RichParagraph] = []
        var inCodeBlock = false
        var codeLanguage: String?
        var codeLines: [String] = []

        func flushParagraphs() {
            if !currentParagraphs.isEmpty {
                segments.append(.richText(id: UUID(), paragraphs: currentParagraphs))
                currentParagraphs = []
            }
        }

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    currentParagraphs.append(RichParagraph(
                        style: .monostyled,
                        runs: [TextRun(text: codeLines.joined(separator: "\n"))],
                        codeLanguage: codeLanguage
                    ))
                    inCodeBlock = false
                    codeLanguage = nil
                    codeLines = []
                } else {
                    inCodeBlock = true
                    let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    codeLanguage = lang.isEmpty ? nil : lang
                }
                continue
            }

            if inCodeBlock {
                codeLines.append(line)
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraphs()
                segments.append(.divider(id: UUID()))
                continue
            }

            let indentLevel = line.prefix(while: { $0 == " " || $0 == "\t" }).count / 2

            if trimmed.hasPrefix("### ") {
                currentParagraphs.append(RichParagraph(style: .subheading, runs: parseInlineRuns(String(trimmed.dropFirst(4)))))
            } else if trimmed.hasPrefix("## ") {
                currentParagraphs.append(RichParagraph(style: .heading, runs: parseInlineRuns(String(trimmed.dropFirst(3)))))
            } else if trimmed.hasPrefix("# ") {
                currentParagraphs.append(RichParagraph(style: .title, runs: parseInlineRuns(String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("> ") {
                currentParagraphs.append(RichParagraph(style: .blockQuote, runs: parseInlineRuns(String(trimmed.dropFirst(2))), indentLevel: indentLevel))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                currentParagraphs.append(RichParagraph(style: .checklist, runs: parseInlineRuns(String(trimmed.dropFirst(6))), isChecked: true, indentLevel: indentLevel))
            } else if trimmed.hasPrefix("- [ ] ") {
                currentParagraphs.append(RichParagraph(style: .checklist, runs: parseInlineRuns(String(trimmed.dropFirst(6))), isChecked: false, indentLevel: indentLevel))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                currentParagraphs.append(RichParagraph(style: .bulletList, runs: parseInlineRuns(String(trimmed.dropFirst(2))), indentLevel: indentLevel))
            } else if let numberedRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                let body = String(trimmed[numberedRange.upperBound...])
                currentParagraphs.append(RichParagraph(style: .numberedList, runs: parseInlineRuns(body), indentLevel: indentLevel))
            } else {
                currentParagraphs.append(RichParagraph(style: .body, runs: parseInlineRuns(line), indentLevel: indentLevel))
            }
        }

        if inCodeBlock && !codeLines.isEmpty {
            currentParagraphs.append(RichParagraph(
                style: .monostyled,
                runs: [TextRun(text: codeLines.joined(separator: "\n"))],
                codeLanguage: codeLanguage
            ))
        }
        flushParagraphs()

        if segments.isEmpty {
            return .empty()
        }
        return NoteDocument(schemaVersion: NoteDocument.currentSchemaVersion, segments: segments)
    }

    // MARK: - Private Helpers

    private func parseInlineRuns(_ text: String) -> [TextRun] {
        // Preserve full text cleanly; handle basic **bold** and `code` tokens simply or keep intact.
        [TextRun(text: text)]
    }

    private func renderMarkdownRuns(_ runs: [TextRun]) -> String {
        runs.map { run in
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
