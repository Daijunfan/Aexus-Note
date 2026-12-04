import Foundation
import AppKit
import PDFKit
import AexusCore

// MARK: - Unified Reader Document Render Payload & Background Cache

public struct StudyRichChapter: Identifiable, Equatable, Sendable {
    public let id: String
    public let index: Int
    public let title: String
    public let htmlBody: String
    public let plainText: String

    public init(id: String, index: Int, title: String, htmlBody: String, plainText: String) {
        self.id = id
        self.index = index
        self.title = title
        self.htmlBody = htmlBody
        self.plainText = plainText
    }
}

public struct StudyRichDocumentPayload: Equatable, Sendable {
    public enum ContentStyle: Equatable, Sendable {
        case article       // Editorial reading typography (Markdown, Web Reader, RichText, PlainText prose)
        case book          // Serif book typography (EPUB)
        case webIntact     // Original HTML page layout preserved alongside Reader Article mode
        case code(language: String)
    }

    public let title: String
    public let author: String?
    public let sourceURL: String?
    public let baseURL: URL?
    public let style: ContentStyle
    public let chapters: [StudyRichChapter]
    /// Optional alternate intact HTML when a Web/HTML document supports switching between Reader Mode and Original Layout.
    public let originalHTML: String?
    public let outline: [StudyOutlineItem]

    public init(
        title: String,
        author: String? = nil,
        sourceURL: String? = nil,
        baseURL: URL? = nil,
        style: ContentStyle = .article,
        chapters: [StudyRichChapter],
        originalHTML: String? = nil,
        outline: [StudyOutlineItem] = []
    ) {
        self.title = title
        self.author = author
        self.sourceURL = sourceURL
        self.baseURL = baseURL
        self.style = style
        self.chapters = chapters
        self.originalHTML = originalHTML
        self.outline = outline
    }

    public var supportsReaderModeToggle: Bool {
        originalHTML != nil && !(originalHTML?.isEmpty ?? true)
    }

    public func search(query rawQuery: String, maxResults: Int = 200) -> [StudySearchHit] {
        let needle = rawQuery
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, maxResults > 0 else { return [] }

        var hits: [StudySearchHit] = []
        for chapter in chapters {
            let text = chapter.plainText
            guard !text.isEmpty else { continue }
            var searchRange = text.startIndex..<text.endIndex
            while let found = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
                let prefixStart = text.index(found.lowerBound, offsetBy: -38, limitedBy: text.startIndex) ?? text.startIndex
                let suffixEnd = text.index(found.upperBound, offsetBy: 56, limitedBy: text.endIndex) ?? text.endIndex
                let lead = prefixStart > text.startIndex ? "…" : ""
                let trail = suffixEnd < text.endIndex ? "…" : ""
                let snippet = lead + String(text[prefixStart..<suffixEnd])
                    .replacingOccurrences(of: "\n", with: " ") + trail

                hits.append(
                    StudySearchHit(
                        pageIndex: chapter.index,
                        chapterId: chapter.id,
                        chapterTitle: chapter.title,
                        snippet: snippet,
                        matchedText: String(text[found])
                    )
                )
                if hits.count >= maxResults { return hits }
                searchRange = found.upperBound..<text.endIndex
            }
        }
        return hits
    }
}

public enum StudyLoadedDocumentContent: @unchecked Sendable {
    case pdf(document: PDFDocument, outline: [StudyOutlineItem])
    case rich(payload: StudyRichDocumentPayload)
    case image(image: NSImage, pixelSize: CGSize, fileSizeBytes: Int64)
}

// MARK: - Actor-Based Background LRU Document Content Cache

public actor StudyDocumentContentCache {
    public static let shared = StudyDocumentContentCache()

    typealias Parser = @Sendable (
        URL, StudyReaderContentKind, String, String?
    ) async throws -> StudyLoadedDocumentContent

    private struct CacheKey: Hashable, Sendable {
        let documentId: UUID
        let fileURL: URL
        let format: String
        let fallbackTitle: String
        let sourceURL: String?
    }

    private struct FileVersion: Equatable, Sendable {
        let modificationDate: Date?
        let size: UInt64?
    }

    private struct CacheEntry {
        let key: CacheKey
        let version: FileVersion
        let content: StudyLoadedDocumentContent
        var lastAccessed: Date
    }

    private struct InFlight {
        let version: FileVersion
        let token: UUID
        let task: Task<StudyLoadedDocumentContent, Error>
    }

    private var entries: [CacheKey: CacheEntry] = [:]
    private var inFlight: [CacheKey: InFlight] = [:]
    private let maxEntries = 18
    private let parser: Parser
    private let admission: StudyWorkAdmission

    init(
        admission: StudyWorkAdmission = .shared,
        parser: @escaping Parser = { fileURL, formatKind, fallbackTitle, sourceURL in
            try StudyMultiFormatParser.parse(
                fileURL: fileURL,
                formatKind: formatKind,
                fallbackTitle: fallbackTitle,
                sourceURL: sourceURL
            )
        }
    ) {
        self.parser = parser
        self.admission = admission
    }

    public func load(
        documentId: UUID,
        fileURL: URL,
        formatKind: StudyReaderContentKind,
        fallbackTitle: String,
        sourceURL: String?
    ) async throws -> StudyLoadedDocumentContent {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let version = FileVersion(
            modificationDate: attrs?[.modificationDate] as? Date,
            size: (attrs?[.size] as? NSNumber)?.uint64Value
        )
        let cacheKey = CacheKey(
            documentId: documentId,
            fileURL: fileURL,
            format: formatKind.rawValue,
            fallbackTitle: fallbackTitle,
            sourceURL: sourceURL
        )

        if var existing = entries[cacheKey], existing.version == version {
            existing.lastAccessed = Date()
            entries[cacheKey] = existing
            return existing.content
        }

        let flight: InFlight
        if let existing = inFlight[cacheKey], existing.version == version {
            flight = existing
        } else {
            let parser = self.parser
            let admission = self.admission
            let task = Task {
                try await admission.run(kind: .content, priority: .userInitiated) {
                    try await parser(fileURL, formatKind, fallbackTitle, sourceURL)
                }
            }
            flight = InFlight(version: version, token: UUID(), task: task)
            inFlight[cacheKey] = flight
        }

        do {
            let content = try await flight.task.value
            // Invalidation or a newer file version may replace this flight while suspended.
            if inFlight[cacheKey]?.token == flight.token {
                inFlight.removeValue(forKey: cacheKey)
                entries[cacheKey] = CacheEntry(
                    key: cacheKey,
                    version: version,
                    content: content,
                    lastAccessed: Date()
                )
                evictIfNeeded()
            }
            return content
        } catch {
            if inFlight[cacheKey]?.token == flight.token {
                inFlight.removeValue(forKey: cacheKey)
            }
            throw error
        }
    }

    public func invalidate(documentId: UUID) {
        entries = entries.filter { $0.key.documentId != documentId }
        // Existing callers retain their task; its result can no longer refill this cache.
        inFlight = inFlight.filter { $0.key.documentId != documentId }
    }

    private func evictIfNeeded() {
        guard entries.count > maxEntries else { return }
        let sorted = entries.values.sorted { $0.lastAccessed < $1.lastAccessed }
        let dropCount = entries.count - maxEntries
        for item in sorted.prefix(dropCount) {
            entries.removeValue(forKey: item.key)
        }
    }
}

// MARK: - Format Classification Seam

public enum StudyReaderContentKind: String, Sendable {
    case pdf
    case epub
    case web
    case html
    case markdown
    case plainText
    case richText
    case image

    public static func resolve(format: StudyDocumentFormat, fileURL: URL) -> StudyReaderContentKind {
        switch format {
        case .pdf: return .pdf
        case .epub: return .epub
        case .web: return .web
        case .html: return .html
        case .markdown: return .markdown
        case .richText: return .richText
        case .image: return .image
        case .plainText:
            return fromExtension(fileURL.pathExtension.lowercased()) ?? .plainText
        }
    }

    public static func resolve(formatRawValue: String, fileURL: URL) -> StudyReaderContentKind {
        resolve(format: StudyDocumentFormat.fromStorageString(formatRawValue), fileURL: fileURL)
    }

    public static func fromExtension(_ ext: String) -> StudyReaderContentKind? {
        switch ext.lowercased() {
        case "pdf": return .pdf
        case "epub": return .epub
        case "html", "htm", "xhtml", "mhtml", "webarchive": return .html
        case "md", "markdown", "mdown", "mkd": return .markdown
        case "rtf", "rtfd", "docx", "doc": return .richText
        case "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "gif", "bmp": return .image
        case "txt", "text", "log", "json", "swift", "py", "ts", "tsx", "js", "jsx", "rs", "go",
             "c", "cc", "cpp", "h", "hpp", "m", "mm", "java", "kt", "css", "scss", "sql",
             "yaml", "yml", "toml", "xml", "sh", "bash", "zsh", "rb", "php", "csv", "tsv", "ini", "conf":
            return .plainText
        default:
            return nil
        }
    }

    public static let codeExtensions: Set<String> = [
        "json", "swift", "py", "ts", "tsx", "js", "jsx", "rs", "go",
        "c", "cc", "cpp", "h", "hpp", "m", "mm", "java", "kt", "css", "scss",
        "sql", "yaml", "yml", "toml", "xml", "sh", "bash", "zsh", "rb", "php", "ini", "conf"
    ]
}

// MARK: - Multi-Format Background Parser (PDF / EPUB / Web / HTML / Markdown / Code / DOCX / RTF / Image)

public enum StudyMultiFormatParser {
    public enum ParseError: LocalizedError {
        case fileMissing(String)
        case invalidPDF(String)
        case invalidImage(String)
        case unreadableFile(String)

        public var errorDescription: String? {
            switch self {
            case .fileMissing(let path):
                return L10n.t("未找到文件：\(path)", "File not found: \(path)")
            case .invalidPDF(let name):
                return L10n.t("PDF 文件损坏或受密码保护：\(name)", "Unable to open PDF (damaged or password protected): \(name)")
            case .invalidImage(let name):
                return L10n.t("无法解码图片文件：\(name)", "Unable to decode image: \(name)")
            case .unreadableFile(let name):
                return L10n.t("无法读取文档内容：\(name)", "Unable to read document: \(name)")
            }
        }
    }

    public static func parse(
        fileURL: URL,
        formatKind: StudyReaderContentKind,
        fallbackTitle: String,
        sourceURL: String?
    ) throws -> StudyLoadedDocumentContent {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw ParseError.fileMissing(fileURL.path)
        }

        switch formatKind {
        case .pdf:
            guard let pdf = PDFDocument(url: fileURL), pdf.pageCount > 0 else {
                throw ParseError.invalidPDF(fileURL.lastPathComponent)
            }
            let outline = extractPDFOutline(from: pdf)
            return .pdf(document: pdf, outline: outline)

        case .epub:
            let payload = parseEPUB(fileURL: fileURL, fallbackTitle: fallbackTitle)
            return .rich(payload: payload)

        case .web, .html:
            let payload = try parseHTMLOrWebArchive(
                fileURL: fileURL,
                fallbackTitle: fallbackTitle,
                sourceURL: sourceURL,
                isWebSnapshot: formatKind == .web
            )
            return .rich(payload: payload)

        case .markdown:
            let payload = try parseMarkdown(fileURL: fileURL, fallbackTitle: fallbackTitle)
            return .rich(payload: payload)

        case .plainText:
            let payload = try parsePlainTextOrCode(fileURL: fileURL, fallbackTitle: fallbackTitle)
            return .rich(payload: payload)

        case .richText:
            let payload = try parseRichTextOrOffice(fileURL: fileURL, fallbackTitle: fallbackTitle)
            return .rich(payload: payload)

        case .image:
            guard let img = NSImage(contentsOf: fileURL) else {
                throw ParseError.invalidImage(fileURL.lastPathComponent)
            }
            let rep = img.representations.first
            let pxSize = CGSize(
                width: CGFloat(rep?.pixelsWide ?? Int(img.size.width)),
                height: CGFloat(rep?.pixelsHigh ?? Int(img.size.height))
            )
            let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
            let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            return .image(image: img, pixelSize: pxSize, fileSizeBytes: bytes)
        }
    }

    // MARK: - 1. PDF Outline Extraction

    public static func extractPDFOutline(from pdf: PDFDocument) -> [StudyOutlineItem] {
        guard let root = pdf.outlineRoot else { return [] }
        func walk(_ parent: PDFOutline, level: Int) -> [StudyOutlineItem] {
            var items: [StudyOutlineItem] = []
            for idx in 0..<parent.numberOfChildren {
                guard let child = parent.child(at: idx) else { continue }
                let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let destPage = child.destination?.page.map { pdf.index(for: $0) } ?? 0
                let safePage = destPage == NSNotFound ? 0 : max(0, destPage)
                let sub = walk(child, level: level + 1)
                if !label.isEmpty || !sub.isEmpty {
                    items.append(
                        StudyOutlineItem(
                            id: "pdf-toc-\(level)-\(idx)-\(safePage)",
                            title: label.isEmpty ? "P.\(safePage + 1)" : label,
                            pageIndex: safePage,
                            level: level,
                            children: sub
                        )
                    )
                }
            }
            return items
        }
        return walk(root, level: 0)
    }

    // MARK: - 2. Rich EPUB Parser (Preserves HTML Structure & Embedded Images!)

    private static func parseEPUB(fileURL: URL, fallbackTitle: String) -> StudyRichDocumentPayload {
        guard let entries = try? StudyNativeZipArchive.extractEntries(from: fileURL), !entries.isEmpty else {
            let fallbackBook = StudyEPUBParser.loadBook(from: fileURL, fallbackTitle: fallbackTitle)
            return payloadFromFlowBook(fallbackBook, style: .book)
        }

        // Reuse StudyEPUBParser for reliable metadata & TOC, while rendering rich XHTML + inline media!
        let parsedFlowBook = StudyEPUBParser.parseEntries(entries, fallbackTitle: fallbackTitle)

        // Find OPF to read spine order directly for faithful XHTML chapter bodies
        let opfPath: String = {
            if let containerData = lookupZipEntry("META-INF/container.xml", in: entries),
               let fullPath = parseContainerOPFPath(containerData) {
                return normalizeZipRelPath(fullPath)
            }
            return entries.keys.first(where: { $0.lowercased().hasSuffix(".opf") }) ?? ""
        }()

        guard !opfPath.isEmpty, let opfData = lookupZipEntry(opfPath, in: entries) else {
            return payloadFromFlowBook(parsedFlowBook, style: .book)
        }

        let opfDir = (opfPath as NSString).deletingLastPathComponent
        let opf = parseSimpleOPF(opfData)
        var chapters: [StudyRichChapter] = []

        for idref in opf.spine {
            guard let item = opf.manifest[idref] else { continue }
            let lowerMedia = item.mediaType.lowercased()
            let lowerHref = item.href.lowercased()
            guard lowerMedia.contains("html") || lowerHref.hasSuffix(".xhtml") || lowerHref.hasSuffix(".html") || lowerHref.hasSuffix(".htm") else {
                continue
            }
            let cleanHref = stripFragment(item.href.removingPercentEncoding ?? item.href)
            let resolvedPath = resolveRelativeZipPath(cleanHref, baseDir: opfDir)
            guard let chapterData = lookupZipEntry(resolvedPath, in: entries),
                  let rawHTML = decodeBestString(from: chapterData) else { continue }

            let chapterDir = (resolvedPath as NSString).deletingLastPathComponent
            let bodyInner = extractHTMLBodyInner(rawHTML)
            let sanitized = sanitizeHTMLForReader(bodyInner)
            let withImages = inlineEPUBImages(in: sanitized, chapterDir: chapterDir, entries: entries)
            let plain = stripHTMLTagsToPlainText(sanitized)
            guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || withImages.contains("<img") else {
                continue
            }

            let idx = chapters.count
            let fallbackChapterTitle = parsedFlowBook.chapters.indices.contains(idx)
                ? parsedFlowBook.chapters[idx].title
                : (extractFirstHeadingText(sanitized) ?? "Chapter \(idx + 1)")
            chapters.append(
                StudyRichChapter(
                    id: idref,
                    index: idx,
                    title: fallbackChapterTitle,
                    htmlBody: withImages,
                    plainText: plain
                )
            )
        }

        if chapters.isEmpty {
            return payloadFromFlowBook(parsedFlowBook, style: .book)
        }

        let outline: [StudyOutlineItem] = parsedFlowBook.outline.isEmpty
            ? chapters.map { StudyOutlineItem(id: $0.id, title: $0.title, pageIndex: $0.index, chapterId: $0.id, level: 0) }
            : parsedFlowBook.outline

        return StudyRichDocumentPayload(
            title: parsedFlowBook.title.isEmpty ? fallbackTitle : parsedFlowBook.title,
            author: parsedFlowBook.author,
            style: .book,
            chapters: chapters,
            outline: outline
        )
    }

    // MARK: - 3. Local HTML / WebArchive / Offline Web Snapshot Parser

    private static func parseHTMLOrWebArchive(
        fileURL: URL,
        fallbackTitle: String,
        sourceURL: String?,
        isWebSnapshot: Bool
    ) throws -> StudyRichDocumentPayload {
        let ext = fileURL.pathExtension.lowercased()
        let rawHTML: String
        var resolvedSourceURL = sourceURL

        if ext == "webarchive" {
            let data = try Data(contentsOf: fileURL)
            let extracted = extractWebArchiveHTML(from: data)
            rawHTML = extracted.html ?? ""
            if resolvedSourceURL == nil {
                resolvedSourceURL = extracted.sourceURL
            }
        } else {
            let data = try Data(contentsOf: fileURL)
            rawHTML = decodeBestString(from: data) ?? ""
        }

        guard !rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParseError.unreadableFile(fileURL.lastPathComponent)
        }

        // Check if this is an Aexus dual-payload offline snapshot containing both clean article + original HTML
        if let metaSource = extractMetaContent(in: rawHTML, name: "aexus:source-url"), !metaSource.isEmpty {
            resolvedSourceURL = metaSource
        }

        let baseURL = resolvedSourceURL.flatMap(URL.init(string:)) ?? fileURL.deletingLastPathComponent()
        let extracted = StudyWebReadability.extract(from: rawHTML, baseURL: baseURL, fallbackTitle: fallbackTitle)

        let articleHTML = extracted.articleHTML
        let intactHTML = extracted.intactHTML
        let plainText = stripHTMLTagsToPlainText(articleHTML)
        let (anchoredArticleHTML, headings) = injectHeadingAnchorsAndExtractOutline(
            html: articleHTML,
            chapterId: "web-0",
            chapterIndex: 0
        )

        let chapter = StudyRichChapter(
            id: "web-0",
            index: 0,
            title: extracted.title,
            htmlBody: anchoredArticleHTML,
            plainText: plainText
        )

        return StudyRichDocumentPayload(
            title: extracted.title,
            author: extracted.byline,
            sourceURL: resolvedSourceURL,
            baseURL: baseURL,
            style: isWebSnapshot ? .webIntact : .article,
            chapters: [chapter],
            originalHTML: intactHTML,
            outline: headings
        )
    }

    private static func extractWebArchiveHTML(from data: Data) -> (html: String?, sourceURL: String?) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let mainResource = plist["WebMainResource"] as? [String: Any],
              let resourceData = mainResource["WebResourceData"] as? Data else {
            return (nil, nil)
        }
        let html = decodeBestString(from: resourceData)
        let urlString = mainResource["WebResourceURL"] as? String
        return (html, urlString)
    }

    // MARK: - 4. Markdown -> Editorial HTML Parser

    private static func parseMarkdown(fileURL: URL, fallbackTitle: String) throws -> StudyRichDocumentPayload {
        let data = try Data(contentsOf: fileURL)
        let raw = decodeBestString(from: data) ?? ""
        let (htmlBody, headings, plainText) = renderMarkdownToHTML(raw, chapterId: "md-0", chapterIndex: 0)
        let title = headings.first?.title ?? fallbackTitle
        let chapter = StudyRichChapter(
            id: "md-0",
            index: 0,
            title: title,
            htmlBody: htmlBody,
            plainText: plainText
        )
        return StudyRichDocumentPayload(
            title: title,
            baseURL: fileURL.deletingLastPathComponent(),
            style: .article,
            chapters: [chapter],
            outline: headings
        )
    }

    // MARK: - 5. Plain Text & Source Code Parser

    private static func parsePlainTextOrCode(fileURL: URL, fallbackTitle: String) throws -> StudyRichDocumentPayload {
        let data = try Data(contentsOf: fileURL)
        let raw = decodeBestString(from: data) ?? ""
        let ext = fileURL.pathExtension.lowercased()

        if StudyReaderContentKind.codeExtensions.contains(ext) {
            let highlighted = renderCodeDocumentHTML(code: raw, language: ext)
            let chapter = StudyRichChapter(
                id: "code-0",
                index: 0,
                title: fileURL.lastPathComponent,
                htmlBody: highlighted,
                plainText: raw
            )
            return StudyRichDocumentPayload(
                title: fallbackTitle,
                style: .code(language: ext.uppercased()),
                chapters: [chapter],
                outline: []
            )
        }

        // Plain prose text
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let paragraphs = normalized.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var htmlParts: [String] = []
        htmlParts.append("<h1>\(escapeHTML(fallbackTitle))</h1>")
        if paragraphs.isEmpty {
            htmlParts.append("<p class=\"empty-muted\">Empty document</p>")
        } else {
            for p in paragraphs {
                let escaped = escapeHTML(p).replacingOccurrences(of: "\n", with: "<br/>")
                htmlParts.append("<p>\(escaped)</p>")
            }
        }

        let chapter = StudyRichChapter(
            id: "txt-0",
            index: 0,
            title: fallbackTitle,
            htmlBody: htmlParts.joined(separator: "\n"),
            plainText: normalized
        )
        return StudyRichDocumentPayload(
            title: fallbackTitle,
            style: .article,
            chapters: [chapter],
            outline: []
        )
    }

    // MARK: - 6. Rich Text & Office Documents (.docx / .rtf / .rtfd / .doc)

    private static func parseRichTextOrOffice(fileURL: URL, fallbackTitle: String) throws -> StudyRichDocumentPayload {
        let ext = fileURL.pathExtension.lowercased()

        // Fast native pure-Swift DOCX parser first (preserves headings, paragraphs, bold/italic, tables, images without AppKit main-thread stalls)
        if ext == "docx", let docxPayload = parseDOCXNative(fileURL: fileURL, fallbackTitle: fallbackTitle) {
            return docxPayload
        }

        // Fallback via NSAttributedString -> clean HTML (supports .rtf, .rtfd, .doc, and complex .docx)
        let docType: NSAttributedString.DocumentType
        switch ext {
        case "rtf": docType = .rtf
        case "rtfd": docType = .rtfd
        case "doc": docType = .docFormat
        case "docx": docType = .officeOpenXML
        default: docType = .rtf
        }

        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: docType]
        let attrString = try NSAttributedString(url: fileURL, options: options, documentAttributes: nil)
        let plainText = attrString.string

        let htmlData = try attrString.data(
            from: NSRange(location: 0, length: attrString.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.html]
        )
        let rawHTML = String(data: htmlData, encoding: .utf8) ?? ""
        let cleanedBody = cleanAttributedStringHTML(extractHTMLBodyInner(rawHTML))
        let (anchored, headings) = injectHeadingAnchorsAndExtractOutline(
            html: cleanedBody,
            chapterId: "rich-0",
            chapterIndex: 0
        )

        let chapter = StudyRichChapter(
            id: "rich-0",
            index: 0,
            title: fallbackTitle,
            htmlBody: anchored.isEmpty ? "<p>\(escapeHTML(plainText).replacingOccurrences(of: "\n", with: "<br/>"))</p>" : anchored,
            plainText: plainText
        )
        return StudyRichDocumentPayload(
            title: fallbackTitle,
            style: .article,
            chapters: [chapter],
            outline: headings
        )
    }

    private static func parseDOCXNative(fileURL: URL, fallbackTitle: String) -> StudyRichDocumentPayload? {
        guard let entries = try? StudyNativeZipArchive.extractEntries(from: fileURL),
              let docXML = lookupZipEntry("word/document.xml", in: entries) else {
            return nil
        }

        var relsMap: [String: String] = [:]
        if let relsData = lookupZipEntry("word/_rels/document.xml.rels", in: entries) {
            relsMap = DOCXRelationshipsParser.parse(data: relsData)
        }

        let parsed = DOCXDocumentXMLParser.parse(data: docXML, rels: relsMap, zipEntries: entries)
        guard !parsed.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let (anchored, headings) = injectHeadingAnchorsAndExtractOutline(
            html: parsed.html,
            chapterId: "docx-0",
            chapterIndex: 0
        )
        let chapter = StudyRichChapter(
            id: "docx-0",
            index: 0,
            title: fallbackTitle,
            htmlBody: anchored,
            plainText: parsed.plainText
        )
        return StudyRichDocumentPayload(
            title: fallbackTitle,
            style: .article,
            chapters: [chapter],
            outline: headings
        )
    }

    // MARK: - Markdown Rendering Engine

    public static func renderMarkdownToHTML(
        _ rawMarkdown: String,
        chapterId: String,
        chapterIndex: Int
    ) -> (html: String, outline: [StudyOutlineItem], plainText: String) {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var htmlParts: [String] = []
        var outline: [StudyOutlineItem] = []
        var plainParts: [String] = []
        var headingCounter = 0

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block ```lang
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = trimmed.hasPrefix("```") ? "```" : "~~~"
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                i += 1
                var codeLines: [String] = []
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                let codeText = codeLines.joined(separator: "\n")
                plainParts.append(codeText)
                let langBadge = lang.isEmpty ? "" : "<div class=\"code-lang\">\(escapeHTML(lang.uppercased()))</div>"
                let highlighted = highlightCodeSyntax(codeText, language: lang)
                htmlParts.append("<div class=\"code-block\">\(langBadge)<pre><code>\(highlighted)</code></pre></div>")
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                htmlParts.append("<hr/>")
                i += 1
                continue
            }

            // ATX Headings
            if let heading = parseATXHeading(trimmed) {
                headingCounter += 1
                let anchorId = "h-\(chapterIndex)-\(headingCounter)"
                let inlineHTML = renderInlineMarkdown(heading.text)
                let cleanTitle = stripHTMLTagsToPlainText(inlineHTML)
                htmlParts.append("<h\(heading.level) id=\"\(anchorId)\">\(inlineHTML)</h\(heading.level)>")
                plainParts.append(cleanTitle)
                outline.append(
                    StudyOutlineItem(
                        id: "\(chapterId)-\(anchorId)",
                        title: cleanTitle,
                        pageIndex: chapterIndex,
                        chapterId: "\(chapterId)#\(anchorId)",
                        level: max(0, heading.level - 1)
                    )
                )
                i += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") {
                        quoteLines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                        i += 1
                    } else {
                        break
                    }
                }
                let combined = quoteLines.joined(separator: "\n")
                plainParts.append(combined)
                let inner = quoteLines.map { renderInlineMarkdown($0) }.joined(separator: "<br/>")
                htmlParts.append("<blockquote><p>\(inner)</p></blockquote>")
                continue
            }

            // GFM Pipe Table
            if trimmed.contains("|"), i + 1 < lines.count, isMarkdownTableSeparator(lines[i + 1]) {
                let headerCells = splitMarkdownTableRow(trimmed)
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    guard rowTrimmed.contains("|"), !rowTrimmed.isEmpty else { break }
                    bodyRows.append(splitMarkdownTableRow(rowTrimmed))
                    i += 1
                }
                var table = "<div class=\"table-wrap\"><table><thead><tr>"
                for cell in headerCells {
                    table += "<th>\(renderInlineMarkdown(cell))</th>"
                }
                table += "</tr></thead><tbody>"
                for row in bodyRows {
                    table += "<tr>"
                    for cell in row {
                        table += "<td>\(renderInlineMarkdown(cell))</td>"
                    }
                    table += "</tr>"
                    plainParts.append(row.joined(separator: " | "))
                }
                table += "</tbody></table></div>"
                htmlParts.append(table)
                continue
            }

            // Unordered / Task List
            if isUnorderedListLine(trimmed) {
                var itemsHTML: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard isUnorderedListLine(t) else { break }
                    let body = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if body.hasPrefix("[ ] ") {
                        let task = String(body.dropFirst(4))
                        plainParts.append(task)
                        itemsHTML.append("<li class=\"task-item\"><span class=\"task-box\">☐</span> \(renderInlineMarkdown(task))</li>")
                    } else if body.lowercased().hasPrefix("[x] ") {
                        let task = String(body.dropFirst(4))
                        plainParts.append(task)
                        itemsHTML.append("<li class=\"task-item checked\"><span class=\"task-box\">☑</span> \(renderInlineMarkdown(task))</li>")
                    } else {
                        plainParts.append(body)
                        itemsHTML.append("<li>\(renderInlineMarkdown(body))</li>")
                    }
                    i += 1
                }
                htmlParts.append("<ul>\(itemsHTML.joined(separator: "\n"))</ul>")
                continue
            }

            // Ordered List
            if let _ = orderedListContent(trimmed) {
                var itemsHTML: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let content = orderedListContent(t) else { break }
                    plainParts.append(content)
                    itemsHTML.append("<li>\(renderInlineMarkdown(content))</li>")
                    i += 1
                }
                htmlParts.append("<ol>\(itemsHTML.joined(separator: "\n"))</ol>")
                continue
            }

            // Standard Paragraph (coalesce contiguous lines)
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let next = lines[i].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("#") || next.hasPrefix("```") || next.hasPrefix("~~~")
                    || next.hasPrefix(">") || isUnorderedListLine(next) || orderedListContent(next) != nil
                    || next == "---" || next == "***" || next == "___" {
                    break
                }
                paraLines.append(next)
                i += 1
            }
            let joined = paraLines.joined(separator: " ")
            plainParts.append(joined)
            htmlParts.append("<p>\(renderInlineMarkdown(joined))</p>")
        }

        return (htmlParts.joined(separator: "\n"), outline, plainParts.joined(separator: "\n"))
    }

    private static func parseATXHeading(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let text = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
        return text.isEmpty ? nil : (level, text)
    }

    private static func isUnorderedListLine(_ trimmed: String) -> Bool {
        trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
    }

    private static func orderedListContent(_ trimmed: String) -> String? {
        guard let dot = trimmed.firstIndex(of: "."), dot > trimmed.startIndex else { return nil }
        let prefix = trimmed[..<dot]
        guard prefix.allSatisfy(\.isNumber) else { return nil }
        let after = trimmed.index(after: dot)
        guard after < trimmed.endIndex, trimmed[after] == " " else { return nil }
        return String(trimmed[trimmed.index(after: after)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isMarkdownTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-") && t.contains("|") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: \t")
        return t.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func splitMarkdownTableRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func renderInlineMarkdown(_ raw: String) -> String {
        var s = escapeHTML(raw)
        // Inline code `...`
        s = replaceRegex(s, pattern: #"`([^`]+)`"#, template: "<code>$1</code>")
        // Images ![alt](url)
        s = replaceRegex(s, pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#, template: "<img src=\"$2\" alt=\"$1\" />")
        // Links [label](url)
        s = replaceRegex(s, pattern: #"\[([^\]]+)\]\(([^)\s]+)\)"#, template: "<a href=\"$2\" target=\"_blank\" rel=\"noopener\">$1</a>")
        // Bold **...** or __...__
        s = replaceRegex(s, pattern: #"\*\*([^*]+)\*\*"#, template: "<strong>$1</strong>")
        s = replaceRegex(s, pattern: #"__([^_]+)__"#, template: "<strong>$1</strong>")
        // Strikethrough ~~...~~
        s = replaceRegex(s, pattern: #"~~([^~]+)~~"#, template: "<del>$1</del>")
        // Italic *...*
        s = replaceRegex(s, pattern: #"(?<!\*)\*([^*]+)\*(?!\*)"#, template: "<em>$1</em>")
        return s
    }

    // MARK: - Lightweight Syntax Highlighting for Code Files & Fenced Blocks

    private static func renderCodeDocumentHTML(code: String, language: String) -> String {
        let normalized = code.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var rows: [String] = []
        rows.reserveCapacity(lines.count)
        for (idx, line) in lines.enumerated() {
            let highlighted = highlightCodeSyntax(line, language: language)
            rows.append("<tr><td class=\"ln\">\(idx + 1)</td><td class=\"lc\">\(highlighted.isEmpty ? " " : highlighted)</td></tr>")
        }
        return "<div class=\"code-doc-header\">\(escapeHTML(language.uppercased())) · \(lines.count) lines</div><table class=\"code-table\"><tbody>\(rows.joined())</tbody></table>"
    }

    private static func highlightCodeSyntax(_ raw: String, language: String) -> String {
        let escaped = escapeHTML(raw)
        let lang = language.lowercased()
        guard !escaped.isEmpty else { return "" }

        var result = escaped
        // Strings (double & single quoted)
        result = replaceRegex(result, pattern: #"(&quot;(?:\\.|[^&]|&(?!quot;))*?&quot;)"#, template: "<span class=\"tok-str\">$1</span>")
        // Line comments // or #
        if ["py", "python", "sh", "bash", "zsh", "yaml", "yml", "rb", "toml"].contains(lang) {
            result = replaceRegex(result, pattern: #"(#.*)$"#, template: "<span class=\"tok-com\">$1</span>")
        } else {
            result = replaceRegex(result, pattern: #"(//.*)$"#, template: "<span class=\"tok-com\">$1</span>")
        }
        // Numbers
        result = replaceRegex(result, pattern: #"\b(\d+(?:\.\d+)?)\b"#, template: "<span class=\"tok-num\">$1</span>")
        // Common keywords
        let kwPattern = #"\b(func|var|let|struct|class|enum|protocol|extension|import|return|if|else|guard|switch|case|for|while|in|async|await|try|catch|throw|throws|public|private|internal|static|final|override|init|self|Self|true|false|nil|def|from|as|with|yield|lambda|None|True|False|function|const|export|default|interface|type|extends|implements|new|this|null|undefined|fn|pub|mut|impl|trait|match|use|mod|package|SELECT|FROM|WHERE|INSERT|UPDATE|DELETE|JOIN|ORDER|GROUP|BY|CREATE|TABLE)\b"#
        result = replaceRegex(result, pattern: kwPattern, template: "<span class=\"tok-kw\">$1</span>")
        return result
    }

    // MARK: - Helpers

    private static func payloadFromFlowBook(_ book: StudyFlowBook, style: StudyRichDocumentPayload.ContentStyle) -> StudyRichDocumentPayload {
        let chapters: [StudyRichChapter] = book.chapters.map { ch in
            var parts: [String] = []
            for block in ch.blocks {
                switch block.kind {
                case .heading(let level, let text):
                    let clamped = min(6, max(1, level))
                    parts.append("<h\(clamped)>\(escapeHTML(text))</h\(clamped)>")
                case .paragraph(let text):
                    parts.append("<p>\(escapeHTML(text))</p>")
                case .blockquote(let text):
                    parts.append("<blockquote><p>\(escapeHTML(text))</p></blockquote>")
                case .codeBlock(let lang, let code):
                    let highlighted = highlightCodeSyntax(code, language: lang)
                    parts.append("<div class=\"code-block\"><pre><code>\(highlighted)</code></pre></div>")
                case .listItem(let marker, let text, _):
                    parts.append("<p class=\"flow-li\"><span class=\"li-mark\">\(escapeHTML(marker))</span> \(escapeHTML(text))</p>")
                case .divider:
                    parts.append("<hr/>")
                }
            }
            return StudyRichChapter(
                id: ch.id,
                index: ch.index,
                title: ch.title,
                htmlBody: parts.joined(separator: "\n"),
                plainText: ch.plainText
            )
        }
        return StudyRichDocumentPayload(
            title: book.title,
            author: book.author,
            style: style,
            chapters: chapters,
            outline: book.outline
        )
    }

    private static func inlineEPUBImages(in html: String, chapterDir: String, entries: [String: Data]) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img\b([^>]*?)src\s*=\s*["']([^"']+)["']([^>]*)>"#, options: [.caseInsensitive]) else {
            return html
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return html }

        var output = html
        for match in matches.reversed() {
            let srcRaw = ns.substring(with: match.range(at: 2))
            if srcRaw.hasPrefix("data:") || srcRaw.hasPrefix("http://") || srcRaw.hasPrefix("https://") {
                continue
            }
            let decoded = srcRaw.removingPercentEncoding ?? srcRaw
            let resolved = resolveRelativeZipPath(stripFragment(decoded), baseDir: chapterDir)
            guard let imgData = lookupZipEntry(resolved, in: entries), imgData.count <= 4 * 1024 * 1024 else {
                continue
            }
            let mime = mimeType(forPath: resolved)
            let b64 = imgData.base64EncodedString()
            let before = ns.substring(with: match.range(at: 1))
            let after = ns.substring(with: match.range(at: 3))
            let replacement = "<img\(before)src=\"data:\(mime);base64,\(b64)\"\(after)>"
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return output
    }

    private static func mimeType(forPath path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        default: return "image/png"
        }
    }

    static func cleanAttributedStringHTML(_ html: String) -> String {
        var s = html
        // Remove fixed inline black/white colors and rigid font-family overrides so our paper theme works seamlessly
        s = replaceRegex(s, pattern: #"(?i)\bcolor\s*:\s*[^;"']+;?"#, template: "")
        s = replaceRegex(s, pattern: #"(?i)\bbackground(?:-color)?\s*:\s*[^;"']+;?"#, template: "")
        s = replaceRegex(s, pattern: #"(?i)\bfont-family\s*:\s*[^;"']+;?"#, template: "")
        s = replaceRegex(s, pattern: #"(?i)\bmargin\s*:\s*[^;"']+;?"#, template: "")
        s = replaceRegex(s, pattern: #"(?i)<span\s+class="Apple-converted-space">\s*</span>"#, template: " ")
        return sanitizeHTMLForReader(s)
    }

    public static func sanitizeHTMLForReader(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"<(script|noscript|iframe|object|embed|style|link|meta|form)\b[^>]*>[\s\S]*?</\1>"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<(link|meta|base)\b[^>]*?/?>"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\son[a-z]+\s*=\s*"[^"]*""#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"\son[a-z]+\s*=\s*'[^']*'"#, with: "", options: [.regularExpression, .caseInsensitive])
        return s
    }

    public static func extractHTMLBodyInner(_ rawHTML: String) -> String {
        if let regex = try? NSRegularExpression(pattern: #"<body\b[^>]*>([\s\S]*?)</body>"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: rawHTML, range: NSRange(location: 0, length: (rawHTML as NSString).length)) {
            return (rawHTML as NSString).substring(with: match.range(at: 1))
        }
        return rawHTML.replacingOccurrences(
            of: #"<head\b[^>]*>[\s\S]*?</head>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
    }

    public static func extractMetaContent(in html: String, name: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let patterns = [
            #"<meta\b[^>]*?(?:name|property)\s*=\s*["']\#(escaped)["'][^>]*?content\s*=\s*["']([^"']+)["'][^>]*>"#,
            #"<meta\b[^>]*?content\s*=\s*["']([^"']+)["'][^>]*?(?:name|property)\s*=\s*["']\#(escaped)["'][^>]*>"#
        ]
        let ns = html as NSString
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
                let value = decodeHTMLEntities(ns.substring(with: match.range(at: 1))).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

    public static func injectHeadingAnchorsAndExtractOutline(
        html: String,
        chapterId: String,
        chapterIndex: Int
    ) -> (html: String, outline: [StudyOutlineItem]) {
        guard let regex = try? NSRegularExpression(pattern: #"<h([1-4])\b([^>]*)>([\s\S]*?)</h\1>"#, options: [.caseInsensitive]) else {
            return (html, [])
        }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (html, []) }

        var result = html
        var items: [StudyOutlineItem] = []
        var collected: [(range: NSRange, level: Int, attrs: String, inner: String, anchorId: String, title: String)] = []

        for (idx, match) in matches.enumerated() {
            let level = Int(ns.substring(with: match.range(at: 1))) ?? 1
            let attrs = ns.substring(with: match.range(at: 2))
            let inner = ns.substring(with: match.range(at: 3))
            let title = stripHTMLTagsToPlainText(inner).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let anchorId = "sec-\(chapterIndex)-\(idx + 1)"
            collected.append((match.range, level, attrs, inner, anchorId, title))
            items.append(
                StudyOutlineItem(
                    id: "\(chapterId)-\(anchorId)",
                    title: title,
                    pageIndex: chapterIndex,
                    chapterId: "\(chapterId)#\(anchorId)",
                    level: max(0, level - 1)
                )
            )
        }

        for item in collected.reversed() {
            if let swiftRange = Range(item.range, in: result) {
                let cleanAttrs = item.attrs.replacingOccurrences(of: #"\sid\s*=\s*["'][^"']*["']"#, with: "", options: [.regularExpression, .caseInsensitive])
                result.replaceSubrange(swiftRange, with: "<h\(item.level) id=\"\(item.anchorId)\"\(cleanAttrs)>\(item.inner)</h\(item.level)>")
            }
        }

        return (result, items)
    }

    private static func extractFirstHeadingText(_ html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<h[1-3]\b[^>]*>([\s\S]*?)</h[1-3]>"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) else {
            return nil
        }
        let text = stripHTMLTagsToPlainText((html as NSString).substring(with: match.range(at: 1)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public static func stripHTMLTagsToPlainText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"</(p|div|h[1-6]|li|tr|blockquote|section|article)>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        text = decodeHTMLEntities(text)
        text = text.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeHTMLEntities(_ raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&lsquo;", with: "‘")
            .replacingOccurrences(of: "&rsquo;", with: "’")

        if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#) {
            let ns = s as NSString
            let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let code = ns.substring(with: m.range(at: 1))
                let scalarVal: UInt32? = code.hasPrefix("x") || code.hasPrefix("X")
                    ? UInt32(code.dropFirst(), radix: 16)
                    : UInt32(code, radix: 10)
                if let scalarVal, let scalar = UnicodeScalar(scalarVal), let range = Range(m.range, in: s) {
                    s.replaceSubrange(range, with: String(scalar))
                }
            }
        }
        return s
    }

    public static func escapeHTML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    public static func decodeBestString(from data: Data, textEncodingName: String? = nil) -> String? {
        if let name = textEncodingName?.lowercased() {
            if name.contains("gb18030") || name.contains("gbk") || name.contains("gb2312") {
                let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
                if let str = String(data: data, encoding: String.Encoding(rawValue: cfEnc)) {
                    return str
                }
            }
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) { return gb }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        return String(data: data, encoding: .isoLatin1)
    }

    private static func replaceRegex(_ input: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return input }
        let ns = input as NSString
        return regex.stringByReplacingMatches(in: input, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    // MARK: - Lightweight ZIP/OPF/DOCX XML Helpers

    private static func lookupZipEntry(_ path: String, in entries: [String: Data]) -> Data? {
        let norm = normalizeZipRelPath(path)
        if let exact = entries[norm] { return exact }
        let lower = norm.lowercased()
        return entries.first(where: { $0.key.lowercased() == lower })?.value
    }

    private static func normalizeZipRelPath(_ raw: String) -> String {
        var parts: [String] = []
        for seg in raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if seg == "." || seg.isEmpty { continue }
            if seg == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else {
                parts.append(String(seg))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func stripFragment(_ href: String) -> String {
        if let idx = href.firstIndex(of: "#") { return String(href[..<idx]) }
        return href
    }

    private static func resolveRelativeZipPath(_ href: String, baseDir: String) -> String {
        baseDir.isEmpty ? normalizeZipRelPath(href) : normalizeZipRelPath(baseDir + "/" + href)
    }

    private static func parseContainerOPFPath(_ data: Data) -> String? {
        guard let str = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #"full-path\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: str, range: NSRange(location: 0, length: (str as NSString).length)) else {
            return nil
        }
        return (str as NSString).substring(with: match.range(at: 1))
    }

    private struct SimpleOPF {
        var manifest: [String: (href: String, mediaType: String)] = [:]
        var spine: [String] = []
    }

    private static func parseSimpleOPF(_ data: Data) -> SimpleOPF {
        let delegate = SimpleOPFDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.result
    }

    private final class SimpleOPFDelegate: NSObject, XMLParserDelegate {
        var result = SimpleOPF()
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
            if local == "item", let id = attributeDict["id"], let href = attributeDict["href"] {
                result.manifest[id] = (href, attributeDict["media-type"] ?? "")
            } else if local == "itemref", let idref = attributeDict["idref"] {
                if attributeDict["linear"]?.lowercased() != "no" {
                    result.spine.append(idref)
                }
            }
        }
    }
}

// MARK: - Native Pure-Swift DOCX XML -> Clean HTML Parser

private final class DOCXRelationshipsParser: NSObject, XMLParserDelegate {
    private var map: [String: String] = [:]

    static func parse(data: Data) -> [String: String] {
        let del = DOCXRelationshipsParser()
        let parser = XMLParser(data: data)
        parser.delegate = del
        _ = parser.parse()
        return del.map
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "relationship", let id = attributeDict["Id"], let target = attributeDict["Target"] {
            map[id] = target
        }
    }
}

private final class DOCXDocumentXMLParser: NSObject, XMLParserDelegate {
    private let rels: [String: String]
    private let zipEntries: [String: Data]

    private var htmlParts: [String] = []
    private var plainParts: [String] = []

    private var inParagraph = false
    private var inRun = false
    private var inText = false
    private var inTable = false
    private var inTableRow = false
    private var inTableCell = false

    private var currentParagraphStyle: String = ""
    private var isListParagraph = false
    private var currentParagraphHTML = ""
    private var currentParagraphPlain = ""

    private var runBold = false
    private var runItalic = false
    private var runUnderline = false
    private var runTextBuffer = ""

    private init(rels: [String: String], zipEntries: [String: Data]) {
        self.rels = rels
        self.zipEntries = zipEntries
    }

    static func parse(data: Data, rels: [String: String], zipEntries: [String: Data]) -> (html: String, plainText: String) {
        let del = DOCXDocumentXMLParser(rels: rels, zipEntries: zipEntries)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = del
        _ = parser.parse()
        return (del.htmlParts.joined(separator: "\n"), del.plainParts.joined(separator: "\n"))
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "tbl":
            inTable = true
            htmlParts.append("<div class=\"table-wrap\"><table><tbody>")
        case "tr":
            if inTable {
                inTableRow = true
                htmlParts.append("<tr>")
            }
        case "tc":
            if inTableRow {
                inTableCell = true
                htmlParts.append("<td>")
            }
        case "p":
            inParagraph = true
            currentParagraphStyle = ""
            isListParagraph = false
            currentParagraphHTML = ""
            currentParagraphPlain = ""
        case "pStyle":
            if inParagraph, let val = attributeDict["w:val"] ?? attributeDict["val"] {
                currentParagraphStyle = val
            }
        case "numPr":
            if inParagraph { isListParagraph = true }
        case "r":
            inRun = true
            runBold = false
            runItalic = false
            runUnderline = false
            runTextBuffer = ""
        case "b":
            if inRun, (attributeDict["w:val"] ?? attributeDict["val"]) != "0" { runBold = true }
        case "i":
            if inRun, (attributeDict["w:val"] ?? attributeDict["val"]) != "0" { runItalic = true }
        case "u":
            if inRun, (attributeDict["w:val"] ?? attributeDict["val"]) != "none" { runUnderline = true }
        case "t":
            if inRun { inText = true }
        case "br":
            if inRun {
                currentParagraphHTML += "<br/>"
                currentParagraphPlain += "\n"
            }
        case "tab":
            if inRun {
                currentParagraphHTML += "&emsp;"
                currentParagraphPlain += "\t"
            }
        case "blip":
            if let embedId = attributeDict["r:embed"] ?? attributeDict["embed"],
               let target = rels[embedId] {
                let normalizedTarget = target.hasPrefix("/") ? String(target.dropFirst()) : "word/\(target)"
                let lower = normalizedTarget.lowercased()
                if let imgData = zipEntries.first(where: { $0.key.lowercased() == lower })?.value,
                   imgData.count <= 4 * 1024 * 1024 {
                    let ext = (normalizedTarget as NSString).pathExtension.lowercased()
                    let mime = ext == "jpg" || ext == "jpeg" ? "image/jpeg" : (ext == "gif" ? "image/gif" : "image/png")
                    currentParagraphHTML += "<img src=\"data:\(mime);base64,\(imgData.base64EncodedString())\" />"
                }
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText {
            runTextBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch local {
        case "t":
            inText = false
        case "r":
            if !runTextBuffer.isEmpty {
                currentParagraphPlain += runTextBuffer
                var chunk = StudyMultiFormatParser.escapeHTML(runTextBuffer)
                if runBold { chunk = "<strong>\(chunk)</strong>" }
                if runItalic { chunk = "<em>\(chunk)</em>" }
                if runUnderline { chunk = "<u>\(chunk)</u>" }
                currentParagraphHTML += chunk
                runTextBuffer = ""
            }
            inRun = false
        case "p":
            let trimmedPlain = currentParagraphPlain.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPlain.isEmpty || currentParagraphHTML.contains("<img") {
                if !trimmedPlain.isEmpty { plainParts.append(trimmedPlain) }
                let lowerStyle = currentParagraphStyle.lowercased()
                if inTableCell {
                    htmlParts.append("<p>\(currentParagraphHTML)</p>")
                } else if lowerStyle.contains("title") && !lowerStyle.contains("sub") {
                    htmlParts.append("<h1>\(currentParagraphHTML)</h1>")
                } else if lowerStyle.contains("heading1") || lowerStyle == "1" {
                    htmlParts.append("<h1>\(currentParagraphHTML)</h1>")
                } else if lowerStyle.contains("heading2") || lowerStyle == "2" {
                    htmlParts.append("<h2>\(currentParagraphHTML)</h2>")
                } else if lowerStyle.contains("heading3") || lowerStyle == "3" {
                    htmlParts.append("<h3>\(currentParagraphHTML)</h3>")
                } else if lowerStyle.contains("heading4") || lowerStyle == "4" {
                    htmlParts.append("<h4>\(currentParagraphHTML)</h4>")
                } else if isListParagraph {
                    htmlParts.append("<p class=\"flow-li\"><span class=\"li-mark\">•</span> \(currentParagraphHTML)</p>")
                } else {
                    htmlParts.append("<p>\(currentParagraphHTML)</p>")
                }
            }
            inParagraph = false
        case "tc":
            if inTableCell {
                htmlParts.append("</td>")
                inTableCell = false
            }
        case "tr":
            if inTableRow {
                htmlParts.append("</tr>")
                inTableRow = false
            }
        case "tbl":
            if inTable {
                htmlParts.append("</tbody></table></div>")
                inTable = false
            }
        default:
            break
        }
    }
}
