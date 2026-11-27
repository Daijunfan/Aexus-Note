import Foundation
import SwiftUI
import AppKit
import Compression
import AexusCore

// MARK: - Structured Flow Book & Chapter Models (.epub / .markdown / .text)

public enum StudyFlowBlockKind: Equatable, Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case blockquote(text: String)
    case codeBlock(language: String, code: String)
    case listItem(marker: String, text: String, isChecked: Bool?)
    case divider
}

public struct StudyFlowBlock: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let index: Int
    public let kind: StudyFlowBlockKind

    public init(id: String, index: Int, kind: StudyFlowBlockKind) {
        self.id = id
        self.index = index
        self.kind = kind
    }

    public var searchableText: String {
        switch kind {
        case .heading(_, let text),
             .paragraph(let text),
             .blockquote(let text),
             .listItem(_, let text, _):
            return text
        case .codeBlock(_, let code):
            return code
        case .divider:
            return ""
        }
    }
}

public struct StudyFlowChapter: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let index: Int
    public let title: String
    public let blocks: [StudyFlowBlock]
    public let plainText: String

    public init(id: String, index: Int, title: String, blocks: [StudyFlowBlock]) {
        self.id = id
        self.index = index
        self.title = title
        self.blocks = blocks
        self.plainText = blocks
            .map(\.searchableText)
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

public struct StudyFlowBook: Equatable, Sendable {
    public let title: String
    public let author: String?
    public let chapters: [StudyFlowChapter]
    public let outline: [StudyOutlineItem]

    public init(
        title: String,
        author: String? = nil,
        chapters: [StudyFlowChapter],
        outline: [StudyOutlineItem]
    ) {
        self.title = title
        self.author = author
        self.chapters = chapters
        self.outline = outline
    }

    public static func empty(title: String = "Untitled") -> StudyFlowBook {
        StudyFlowBook(
            title: title,
            chapters: [
                StudyFlowChapter(
                    id: "ch-0",
                    index: 0,
                    title: title,
                    blocks: [.init(id: "b-0", index: 0, kind: .paragraph(text: "暂无可显示的文本内容。"))]
                )
            ],
            outline: []
        )
    }

    /// Full-text cross-chapter search with normalized whitespace matching (ported from `pdfTextSearch.ts`).
    public func search(query rawQuery: String, maxResults: Int = 120) -> [StudySearchHit] {
        let needle = rawQuery
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        var hits: [StudySearchHit] = []
        for chapter in chapters {
            for block in chapter.blocks {
                let text = block.searchableText
                guard !text.isEmpty else { continue }
                var searchRange = text.startIndex..<text.endIndex
                while let found = text.range(
                    of: needle,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange
                ) {
                    let prefixStart = text.index(found.lowerBound, offsetBy: -36, limitedBy: text.startIndex) ?? text.startIndex
                    let suffixEnd = text.index(found.upperBound, offsetBy: 52, limitedBy: text.endIndex) ?? text.endIndex
                    let leadEllipsis = prefixStart > text.startIndex ? "…" : ""
                    let trailEllipsis = suffixEnd < text.endIndex ? "…" : ""
                    let snippet = leadEllipsis + String(text[prefixStart..<suffixEnd])
                        .replacingOccurrences(of: "\n", with: " ") + trailEllipsis

                    hits.append(
                        StudySearchHit(
                            pageIndex: chapter.index,
                            chapterId: chapter.id,
                            chapterTitle: chapter.title,
                            snippet: snippet,
                            matchedText: String(text[found])
                        )
                    )
                    if hits.count >= maxResults {
                        return hits
                    }
                    searchRange = found.upperBound..<text.endIndex
                }
            }
        }
        return hits
    }
}

// MARK: - Pure Native ZIP Archive Reader + /usr/bin/unzip Fallback for .epub

public enum StudyNativeZipArchive {
    /// Reads all files inside a `.epub` / `.zip` archive into memory keyed by normalized relative path.
    /// Uses pure-Swift ZIP Central Directory parsing (`COMPRESSION_ZLIB` raw deflate + stored) with `/usr/bin/unzip` fallback.
    public static func extractEntries(from archiveURL: URL) throws -> [String: Data] {
        let archiveData = try Data(contentsOf: archiveURL)
        if let memoryEntries = parseZipInMemory(archiveData), !memoryEntries.isEmpty {
            return memoryEntries
        }
        return try extractViaSystemUnzip(archiveURL: archiveURL)
    }

    public static func parseZipInMemory(_ data: Data) -> [String: Data]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { return nil }

        // Locate End of Central Directory (EOCD) signature 0x06054b50 scanning backwards up to 65KB
        let minOffset = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        for i in stride(from: bytes.count - 22, through: minOffset, by: -1) {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard let eocd = eocdOffset else { return nil }

        let totalEntries = Int(readUInt16LE(bytes, at: eocd + 10))
        let centralDirOffset = Int(readUInt32LE(bytes, at: eocd + 16))
        guard centralDirOffset >= 0, centralDirOffset <= bytes.count else { return nil }

        var entries: [String: Data] = [:]
        var cursor = centralDirOffset

        for _ in 0..<totalEntries {
            guard cursor + 46 <= bytes.count else { break }
            // Central directory file header signature 0x02014b50
            guard bytes[cursor] == 0x50,
                  bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01,
                  bytes[cursor + 3] == 0x02 else {
                break
            }

            let compressionMethod = readUInt16LE(bytes, at: cursor + 10)
            let compressedSize = Int(readUInt32LE(bytes, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(bytes, at: cursor + 24))
            let fileNameLen = Int(readUInt16LE(bytes, at: cursor + 28))
            let extraLen = Int(readUInt16LE(bytes, at: cursor + 30))
            let commentLen = Int(readUInt16LE(bytes, at: cursor + 32))
            let localHeaderOffset = Int(readUInt32LE(bytes, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLen
            guard nameEnd <= bytes.count else { break }
            let rawName = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self)
            let normalizedName = normalizeZipPath(rawName)

            cursor = nameEnd + extraLen + commentLen

            if rawName.hasSuffix("/") || normalizedName.isEmpty {
                continue
            }

            guard localHeaderOffset + 30 <= bytes.count,
                  bytes[localHeaderOffset] == 0x50,
                  bytes[localHeaderOffset + 1] == 0x4B,
                  bytes[localHeaderOffset + 2] == 0x03,
                  bytes[localHeaderOffset + 3] == 0x04 else {
                continue
            }

            let localNameLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(bytes, at: localHeaderOffset + 28))
            let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let payloadEnd = payloadStart + compressedSize
            guard payloadStart >= 0, payloadEnd <= bytes.count else { continue }

            let payloadSlice = Data(bytes[payloadStart..<payloadEnd])
            if compressionMethod == 0 {
                entries[normalizedName] = payloadSlice
            } else if compressionMethod == 8 {
                if let inflated = inflateRawDeflate(payloadSlice, expectedSize: max(uncompressedSize, 64)) {
                    entries[normalizedName] = inflated
                }
            }
        }
        return entries.isEmpty ? nil : entries
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        if compressed.isEmpty { return Data() }
        var dstCapacity = max(expectedSize + 256, compressed.count * 4, 4096)
        let maxCapacity = max(expectedSize * 8, 64 * 1024 * 1024)

        while dstCapacity <= maxCapacity {
            var destination = Data(count: dstCapacity)
            let decodedBytes: Int = destination.withUnsafeMutableBytes { dstPtr in
                compressed.withUnsafeBytes { srcPtr in
                    guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                          let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return compression_decode_buffer(
                        dstBase,
                        dstCapacity,
                        srcBase,
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            if decodedBytes > 0 && decodedBytes < dstCapacity {
                destination.count = decodedBytes
                return destination
            }
            dstCapacity *= 2
        }
        return nil
    }

    private static func extractViaSystemUnzip(archiveURL: URL) throws -> [String: Data] {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusEPUB_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-oq", archiveURL.path, "-d", tempDir.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try proc.run()
        proc.waitUntilExit()

        var entries: [String: Data] = [:]
        if let enumerator = FileManager.default.enumerator(at: tempDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            let prefix = tempDir.standardizedFileURL.path + "/"
            for case let fileURL as URL in enumerator {
                let standardized = fileURL.standardizedFileURL.path
                guard standardized.hasPrefix(prefix) else { continue }
                let rel = normalizeZipPath(String(standardized.dropFirst(prefix.count)))
                if let fileData = try? Data(contentsOf: fileURL) {
                    entries[rel] = fileData
                }
            }
        }
        return entries
    }

    fileprivate static func normalizeZipPath(_ raw: String) -> String {
        var parts: [String] = []
        let cleaned = raw.replacingOccurrences(of: "\\", with: "/")
        for segment in cleaned.split(separator: "/") {
            if segment == "." || segment.isEmpty { continue }
            if segment == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else {
                parts.append(String(segment))
            }
        }
        return parts.joined(separator: "/")
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

// MARK: - Native EPUB OPF / NCX / XHTML Parser

public enum StudyEPUBParser {
    public static func loadBook(from url: URL, fallbackTitle: String) -> StudyFlowBook {
        guard let entries = try? StudyNativeZipArchive.extractEntries(from: url), !entries.isEmpty else {
            return StudyFlowBook.empty(title: fallbackTitle)
        }
        return parseEntries(entries, fallbackTitle: fallbackTitle)
    }

    public static func parseEntries(_ entries: [String: Data], fallbackTitle: String) -> StudyFlowBook {
        // 1. Find OPF path via META-INF/container.xml (or first .opf entry)
        let opfPath: String = {
            if let containerData = lookupEntry("META-INF/container.xml", in: entries),
               let parsedOPF = ContainerXMLDelegate.parseOPFPath(from: containerData) {
                return StudyNativeZipArchive.normalizeZipPath(parsedOPF)
            }
            return entries.keys.first(where: { $0.lowercased().hasSuffix(".opf") }) ?? ""
        }()

        guard !opfPath.isEmpty, let opfData = lookupEntry(opfPath, in: entries) else {
            // Fallback: render any .xhtml / .html entries in alphabetical order
            let htmlKeys = entries.keys
                .filter { $0.lowercased().hasSuffix(".xhtml") || $0.lowercased().hasSuffix(".html") }
                .sorted()
            guard !htmlKeys.isEmpty else { return StudyFlowBook.empty(title: fallbackTitle) }
            var chapters: [StudyFlowChapter] = []
            for (idx, key) in htmlKeys.enumerated() {
                if let d = entries[key] {
                    let parsed = XHTMLChapterConverter.convert(data: d, chapterIndex: idx, defaultTitle: "Chapter \(idx + 1)")
                    chapters.append(parsed)
                }
            }
            let outline = chapters.map {
                StudyOutlineItem(id: $0.id, title: $0.title, pageIndex: $0.index, chapterId: $0.id, level: 0)
            }
            return StudyFlowBook(title: fallbackTitle, chapters: chapters, outline: outline)
        }

        let opfDir = (opfPath as NSString).deletingLastPathComponent
        let pkg = OPFXMLDelegate.parse(data: opfData)
        let bookTitle = pkg.title.isEmpty ? fallbackTitle : pkg.title

        var chapters: [StudyFlowChapter] = []
        var hrefToChapterIndex: [String: Int] = [:]

        for idref in pkg.spineIdRefs {
            guard let item = pkg.manifest[idref] else { continue }
            let mediaLower = item.mediaType.lowercased()
            let hrefLower = item.href.lowercased()
            guard mediaLower.contains("html") || hrefLower.hasSuffix(".xhtml") || hrefLower.hasSuffix(".html") || hrefLower.hasSuffix(".htm") else {
                continue
            }
            let cleanHref = stripFragment(from: item.href.removingPercentEncoding ?? item.href)
            let resolvedPath = resolveRelativePath(cleanHref, baseDir: opfDir)
            guard let chapterData = lookupEntry(resolvedPath, in: entries) else { continue }

            let idx = chapters.count
            let chapter = XHTMLChapterConverter.convert(
                data: chapterData,
                chapterIndex: idx,
                chapterId: idref,
                defaultTitle: "第 \(idx + 1) 章"
            )
            if !chapter.blocks.isEmpty {
                chapters.append(chapter)
                hrefToChapterIndex[resolvedPath.lowercased()] = idx
                hrefToChapterIndex[cleanHref.lowercased()] = idx
            }
        }

        if chapters.isEmpty {
            return StudyFlowBook.empty(title: bookTitle)
        }

        // Parse NCX Table of Contents if available; otherwise derive from chapters & headings
        var outline: [StudyOutlineItem] = []
        if let ncxItem = pkg.manifest.values.first(where: {
            $0.mediaType.lowercased().contains("dtbncx") || $0.href.lowercased().hasSuffix(".ncx")
        }) {
            let ncxPath = resolveRelativePath(stripFragment(from: ncxItem.href), baseDir: opfDir)
            if let ncxData = lookupEntry(ncxPath, in: entries) {
                let ncxDir = (ncxPath as NSString).deletingLastPathComponent
                outline = NCXXMLDelegate.parse(
                    data: ncxData,
                    ncxDir: ncxDir,
                    hrefToChapterIndex: hrefToChapterIndex,
                    chapters: chapters
                )
            }
        }

        if outline.isEmpty {
            outline = chapters.map { ch in
                let subHeadings: [StudyOutlineItem] = ch.blocks.compactMap { block in
                    if case .heading(let level, let text) = block.kind, level >= 2, text != ch.title {
                        return StudyOutlineItem(
                            id: "\(ch.id)-\(block.id)",
                            title: text,
                            pageIndex: ch.index,
                            chapterId: ch.id,
                            level: level - 1
                        )
                    }
                    return nil
                }
                return StudyOutlineItem(
                    id: ch.id,
                    title: ch.title,
                    pageIndex: ch.index,
                    chapterId: ch.id,
                    level: 0,
                    children: subHeadings
                )
            }
        }

        return StudyFlowBook(
            title: bookTitle,
            author: pkg.creator.isEmpty ? nil : pkg.creator,
            chapters: chapters,
            outline: outline
        )
    }

    private static func lookupEntry(_ path: String, in entries: [String: Data]) -> Data? {
        let normalized = StudyNativeZipArchive.normalizeZipPath(path)
        if let exact = entries[normalized] { return exact }
        let lower = normalized.lowercased()
        return entries.first(where: { $0.key.lowercased() == lower })?.value
    }

    fileprivate static func stripFragment(from href: String) -> String {
        if let hashIdx = href.firstIndex(of: "#") {
            return String(href[..<hashIdx])
        }
        return href
    }

    fileprivate static func resolveRelativePath(_ href: String, baseDir: String) -> String {
        if baseDir.isEmpty {
            return StudyNativeZipArchive.normalizeZipPath(href)
        }
        return StudyNativeZipArchive.normalizeZipPath(baseDir + "/" + href)
    }
}

// MARK: - XML Helpers for EPUB Container / OPF / NCX

private final class ContainerXMLDelegate: NSObject, XMLParserDelegate {
    private var opfPath: String?

    static func parseOPFPath(from data: Data) -> String? {
        let delegate = ContainerXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.opfPath
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "rootfile", opfPath == nil, let fullPath = attributeDict["full-path"], !fullPath.isEmpty {
            opfPath = fullPath
        }
    }
}

private final class OPFXMLDelegate: NSObject, XMLParserDelegate {
    struct ManifestItem {
        let id: String
        let href: String
        let mediaType: String
    }

    var title: String = ""
    var creator: String = ""
    var manifest: [String: ManifestItem] = [:]
    var spineIdRefs: [String] = []

    private var activeElement: String = ""
    private var textBuffer: String = ""

    static func parse(data: Data) -> OPFXMLDelegate {
        let delegate = OPFXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        _ = parser.parse()
        return delegate
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        activeElement = local
        textBuffer = ""

        if local == "item",
           let id = attributeDict["id"],
           let href = attributeDict["href"] {
            manifest[id] = ManifestItem(
                id: id,
                href: href,
                mediaType: attributeDict["media-type"] ?? ""
            )
        } else if local == "itemref", let idref = attributeDict["idref"] {
            if attributeDict["linear"]?.lowercased() != "no" {
                spineIdRefs.append(idref)
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if local == "title", title.isEmpty, !trimmed.isEmpty {
            title = trimmed
        } else if local == "creator", creator.isEmpty, !trimmed.isEmpty {
            creator = trimmed
        }
        activeElement = ""
        textBuffer = ""
    }
}

private final class NCXXMLDelegate: NSObject, XMLParserDelegate {
    private final class MutableNavNode {
        var id: String
        var label: String = ""
        var src: String = ""
        var children: [MutableNavNode] = []
        init(id: String) { self.id = id }
    }

    private var stack: [MutableNavNode] = []
    private var roots: [MutableNavNode] = []
    private var inNavLabelText: Bool = false
    private var textBuffer: String = ""

    static func parse(
        data: Data,
        ncxDir: String,
        hrefToChapterIndex: [String: Int],
        chapters: [StudyFlowChapter]
    ) -> [StudyOutlineItem] {
        let delegate = NCXXMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        _ = parser.parse()

        func build(_ nodes: [MutableNavNode], level: Int) -> [StudyOutlineItem] {
            nodes.compactMap { node in
                let cleanSrc = StudyEPUBParser.stripFragment(from: node.src.removingPercentEncoding ?? node.src)
                let resolved = StudyEPUBParser.resolveRelativePath(cleanSrc, baseDir: ncxDir).lowercased()
                let pageIdx = hrefToChapterIndex[resolved]
                    ?? hrefToChapterIndex[cleanSrc.lowercased()]
                    ?? 0
                let chapterId = (pageIdx >= 0 && pageIdx < chapters.count) ? chapters[pageIdx].id : nil
                let title = node.label.isEmpty ? "第 \(pageIdx + 1) 章" : node.label
                return StudyOutlineItem(
                    id: node.id,
                    title: title,
                    pageIndex: pageIdx,
                    chapterId: chapterId,
                    level: level,
                    children: build(node.children, level: level + 1)
                )
            }
        }
        return build(delegate.roots, level: 0)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "navpoint" {
            let node = MutableNavNode(id: attributeDict["id"] ?? UUID().uuidString)
            stack.append(node)
        } else if local == "text", !stack.isEmpty {
            inNavLabelText = true
            textBuffer = ""
        } else if local == "content", let current = stack.last, current.src.isEmpty {
            current.src = attributeDict["src"] ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inNavLabelText {
            textBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.split(separator: ":").last.map(String.init)?.lowercased() ?? elementName.lowercased()
        if local == "text", inNavLabelText {
            inNavLabelText = false
            let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if let current = stack.last, current.label.isEmpty {
                current.label = trimmed
            }
        } else if local == "navpoint", let finished = stack.popLast() {
            if let parent = stack.last {
                parent.children.append(finished)
            } else {
                roots.append(finished)
            }
        }
    }
}

// MARK: - XHTML -> Structured StudyFlowChapter Converter

private enum XHTMLChapterConverter {
    static func convert(
        data: Data,
        chapterIndex: Int,
        chapterId: String? = nil,
        defaultTitle: String
    ) -> StudyFlowChapter {
        let rawHTML = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let resolvedId = chapterId ?? "epub-ch-\(chapterIndex)"

        // Strip <head>, <script>, <style> sections cleanly
        var body = rawHTML.replacingOccurrences(
            of: #"<(head|script|style)\b[^>]*>[\s\S]*?</\1>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        body = body.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        body = body.replacingOccurrences(of: #"<hr\s*/?>"#, with: "\n---DIVIDER---\n", options: [.regularExpression, .caseInsensitive])
        body = body.replacingOccurrences(of: #"</(td|th)>\s*<(td|th)\b[^>]*>"#, with: "  |  ", options: [.regularExpression, .caseInsensitive])

        // Mark block boundaries with explicit tokens so headings, quotes, code, lists, and paragraphs stay distinct
        let blockRules: [(pattern: String, prefix: String)] = [
            (#"<h1\b[^>]*>([\s\S]*?)</h1>"#, "\n@@H1@@$1\n"),
            (#"<h2\b[^>]*>([\s\S]*?)</h2>"#, "\n@@H2@@$1\n"),
            (#"<h3\b[^>]*>([\s\S]*?)</h3>"#, "\n@@H3@@$1\n"),
            (#"<h[4-6]\b[^>]*>([\s\S]*?)</h[4-6]>"#, "\n@@H3@@$1\n"),
            (#"<blockquote\b[^>]*>([\s\S]*?)</blockquote>"#, "\n@@QUOTE@@$1\n"),
            (#"<pre\b[^>]*>([\s\S]*?)</pre>"#, "\n@@CODE@@$1\n"),
            (#"<li\b[^>]*>([\s\S]*?)</li>"#, "\n@@LI@@$1\n"),
            (#"</(p|div|section|article|tr)>"#, "\n")
        ]
        for rule in blockRules {
            body = body.replacingOccurrences(
                of: rule.pattern,
                with: rule.prefix,
                options: [.regularExpression, .caseInsensitive]
            )
        }

        // Remove remaining HTML tags and decode entities
        body = body.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        body = decodeHTMLEntities(body)

        var blocks: [StudyFlowBlock] = []
        var detectedTitle: String?

        for rawLine in body.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let idx = blocks.count
            let blockId = "\(resolvedId)-b\(idx)"

            if trimmed == "---DIVIDER---" {
                blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .divider))
            } else if trimmed.hasPrefix("@@H1@@") {
                let text = cleanInlineSpaces(String(trimmed.dropFirst(6)))
                if !text.isEmpty {
                    if detectedTitle == nil { detectedTitle = text }
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .heading(level: 1, text: text)))
                }
            } else if trimmed.hasPrefix("@@H2@@") {
                let text = cleanInlineSpaces(String(trimmed.dropFirst(6)))
                if !text.isEmpty {
                    if detectedTitle == nil { detectedTitle = text }
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .heading(level: 2, text: text)))
                }
            } else if trimmed.hasPrefix("@@H3@@") {
                let text = cleanInlineSpaces(String(trimmed.dropFirst(6)))
                if !text.isEmpty {
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .heading(level: 3, text: text)))
                }
            } else if trimmed.hasPrefix("@@QUOTE@@") {
                let text = cleanInlineSpaces(String(trimmed.dropFirst(9)))
                if !text.isEmpty {
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .blockquote(text: text)))
                }
            } else if trimmed.hasPrefix("@@CODE@@") {
                let code = String(trimmed.dropFirst(8))
                if !code.isEmpty {
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .codeBlock(language: "code", code: code)))
                }
            } else if trimmed.hasPrefix("@@LI@@") {
                let text = cleanInlineSpaces(String(trimmed.dropFirst(6)))
                if !text.isEmpty {
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .listItem(marker: "•", text: text, isChecked: nil)))
                }
            } else {
                let text = cleanInlineSpaces(trimmed)
                if !text.isEmpty {
                    blocks.append(StudyFlowBlock(id: blockId, index: idx, kind: .paragraph(text: text)))
                }
            }
        }

        return StudyFlowChapter(
            id: resolvedId,
            index: chapterIndex,
            title: detectedTitle ?? defaultTitle,
            blocks: blocks
        )
    }

    private static func cleanInlineSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
        let namedEntities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…"),
            ("&ldquo;", "“"),
            ("&rdquo;", "”"),
            ("&lsquo;", "‘"),
            ("&rsquo;", "’"),
            ("&bull;", "•"),
            ("&copy;", "©")
        ]
        for (entity, replacement) in namedEntities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        // Numeric decimal & hex entities
        if let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9A-Fa-f]+);"#) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                guard let codeRange = Range(match.range(at: 1), in: result),
                      let fullRange = Range(match.range(at: 0), in: result) else { continue }
                let token = String(result[codeRange])
                let codePoint: UInt32? = token.lowercased().hasPrefix("x")
                    ? UInt32(token.dropFirst(), radix: 16)
                    : UInt32(token, radix: 10)
                if let cp = codePoint, let scalar = UnicodeScalar(cp) {
                    result.replaceSubrange(fullRange, with: String(Character(scalar)))
                }
            }
        }
        return result
    }
}

// MARK: - Native Markdown & Plain-Text Flow Parser

public enum StudyMarkdownFlowParser {
    public static func loadBook(from url: URL, format: StudyDocumentFormat, fallbackTitle: String) -> StudyFlowBook {
        let rawText = (try? String(contentsOf: url, encoding: .utf8))
            ?? (try? String(contentsOf: url, encoding: .utf16))
            ?? ""
        return parse(text: rawText, format: format, fallbackTitle: fallbackTitle)
    }

    public static func parse(text rawText: String, format: StudyDocumentFormat, fallbackTitle: String) -> StudyFlowBook {
        let normalized = rawText.replacingOccurrences(of: "\r\n", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return StudyFlowBook.empty(title: fallbackTitle)
        }

        if format == .text {
            return parsePlainText(normalized, fallbackTitle: fallbackTitle)
        }

        let lines = normalized.components(separatedBy: "\n")
        struct PendingChapter {
            var title: String
            var blocks: [StudyFlowBlock]
        }

        var pendingChapters: [PendingChapter] = []
        var currentTitle = fallbackTitle
        var currentBlocks: [StudyFlowBlock] = []

        var inCodeFence = false
        var codeLanguage = ""
        var codeLines: [String] = []
        var paragraphLines: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let joined = paragraphLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphLines.removeAll()
            guard !joined.isEmpty else { return }
            let idx = currentBlocks.count
            currentBlocks.append(
                StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .paragraph(text: joined))
            )
        }

        func flushChapterIfNonEmpty() {
            flushParagraph()
            guard !currentBlocks.isEmpty else { return }
            pendingChapters.append(PendingChapter(title: currentTitle, blocks: currentBlocks))
            currentBlocks.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                if inCodeFence {
                    let idx = currentBlocks.count
                    currentBlocks.append(
                        StudyFlowBlock(
                            id: "b-\(pendingChapters.count)-\(idx)",
                            index: idx,
                            kind: .codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n"))
                        )
                    )
                    codeLines.removeAll()
                    codeLanguage = ""
                    inCodeFence = false
                } else {
                    inCodeFence = true
                    codeLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
                continue
            }

            if inCodeFence {
                codeLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                let idx = currentBlocks.count
                currentBlocks.append(StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .divider))
                continue
            }

            if trimmed.hasPrefix("# ") {
                let heading = cleanMarkdownInline(String(trimmed.dropFirst(2)))
                if !currentBlocks.isEmpty {
                    flushChapterIfNonEmpty()
                } else {
                    flushParagraph()
                }
                currentTitle = heading.isEmpty ? fallbackTitle : heading
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .heading(level: 1, text: currentTitle))
                )
                continue
            }

            if trimmed.hasPrefix("## ") {
                flushParagraph()
                let heading = cleanMarkdownInline(String(trimmed.dropFirst(3)))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .heading(level: 2, text: heading))
                )
                continue
            }

            if trimmed.hasPrefix("### ") || trimmed.hasPrefix("#### ") {
                flushParagraph()
                let dropCount = trimmed.hasPrefix("#### ") ? 5 : 4
                let heading = cleanMarkdownInline(String(trimmed.dropFirst(dropCount)))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .heading(level: 3, text: heading))
                )
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let quote = cleanMarkdownInline(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                if !quote.isEmpty {
                    let idx = currentBlocks.count
                    currentBlocks.append(
                        StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .blockquote(text: quote))
                    )
                }
                continue
            }

            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                flushParagraph()
                let item = cleanMarkdownInline(String(trimmed.dropFirst(6)))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .listItem(marker: "☐", text: item, isChecked: false))
                )
                continue
            }

            if trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ") {
                flushParagraph()
                let item = cleanMarkdownInline(String(trimmed.dropFirst(6)))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .listItem(marker: "☑", text: item, isChecked: true))
                )
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushParagraph()
                let item = cleanMarkdownInline(String(trimmed.dropFirst(2)))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .listItem(marker: "•", text: item, isChecked: nil))
                )
                continue
            }

            if let numberedMatch = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                flushParagraph()
                let marker = String(trimmed[numberedMatch]).trimmingCharacters(in: .whitespaces)
                let item = cleanMarkdownInline(String(trimmed[numberedMatch.upperBound...]))
                let idx = currentBlocks.count
                currentBlocks.append(
                    StudyFlowBlock(id: "b-\(pendingChapters.count)-\(idx)", index: idx, kind: .listItem(marker: marker, text: item, isChecked: nil))
                )
                continue
            }

            paragraphLines.append(cleanMarkdownInline(trimmed))
        }

        if inCodeFence && !codeLines.isEmpty {
            let idx = currentBlocks.count
            currentBlocks.append(
                StudyFlowBlock(
                    id: "b-\(pendingChapters.count)-\(idx)",
                    index: idx,
                    kind: .codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n"))
                )
            )
        }
        flushChapterIfNonEmpty()

        let chapters: [StudyFlowChapter] = pendingChapters.enumerated().map { idx, pending in
            StudyFlowChapter(id: "md-ch-\(idx)", index: idx, title: pending.title, blocks: pending.blocks)
        }
        guard !chapters.isEmpty else { return StudyFlowBook.empty(title: fallbackTitle) }

        let outline: [StudyOutlineItem] = chapters.map { ch in
            let children: [StudyOutlineItem] = ch.blocks.compactMap { block in
                switch block.kind {
                case .heading(let level, let text) where level >= 2:
                    return StudyOutlineItem(
                        id: "\(ch.id)-\(block.id)",
                        title: text,
                        pageIndex: ch.index,
                        chapterId: ch.id,
                        level: level - 1
                    )
                default:
                    return nil
                }
            }
            return StudyOutlineItem(
                id: ch.id,
                title: ch.title,
                pageIndex: ch.index,
                chapterId: ch.id,
                level: 0,
                children: children
            )
        }

        return StudyFlowBook(title: fallbackTitle, chapters: chapters, outline: outline)
    }

    private static func parsePlainText(_ text: String, fallbackTitle: String) -> StudyFlowBook {
        let paragraphs = text
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Paginate very long plain text into ~40-paragraph sections for smooth 120Hz scrolling
        let chunkSize = 40
        var chapters: [StudyFlowChapter] = []
        var cursor = 0
        while cursor < paragraphs.count {
            let end = min(paragraphs.count, cursor + chunkSize)
            let slice = paragraphs[cursor..<end]
            let chIdx = chapters.count
            let blocks: [StudyFlowBlock] = slice.enumerated().map { idx, para in
                StudyFlowBlock(id: "txt-\(chIdx)-\(idx)", index: idx, kind: .paragraph(text: para))
            }
            let title = paragraphs.count <= chunkSize ? fallbackTitle : "第 \(chIdx + 1) 节"
            chapters.append(StudyFlowChapter(id: "txt-ch-\(chIdx)", index: chIdx, title: title, blocks: blocks))
            cursor = end
        }
        if chapters.isEmpty { return StudyFlowBook.empty(title: fallbackTitle) }
        let outline = chapters.map {
            StudyOutlineItem(id: $0.id, title: $0.title, pageIndex: $0.index, chapterId: $0.id, level: 0)
        }
        return StudyFlowBook(title: fallbackTitle, chapters: chapters, outline: outline)
    }

    private static func cleanMarkdownInline(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"`([^`]+)`"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
    }
}

// MARK: - Interactive Flow Reader View (.epub / .markdown / .text)

public struct StudyFlowReaderView: View {
    public let document: StudyDocument
    public let book: StudyFlowBook
    public let excerpts: [StudyExcerpt]
    public let inkStrokes: [StudyInkStroke]
    public let selectedExcerptId: UUID?
    @ObservedObject public var controller: StudyReaderController
    public let paperTone: StudyPaperTone
    public let accentColor: Color
    public let onCreateExcerpt: (StudyExcerptDraft) -> Void
    public let onSelectExcerpt: (StudyExcerpt) -> Void
    public let onAddInkStroke: (StudyInkStroke) -> Void
    public let onDeleteInkStroke: (UUID) -> Void
    public let onUpdateReadingPosition: (_ pageIndex: Int, _ progress: Double) -> Void

    @State private var selectedQuoteDraft: String = ""
    @State private var selectedBlockAnchorId: String? = nil
    @State private var customCommentDraft: String = ""
    @State private var isCommentFieldVisible: Bool = false

    private var activeChapterIndex: Int {
        guard !book.chapters.isEmpty else { return 0 }
        return min(max(0, controller.currentPageIndex), book.chapters.count - 1)
    }

    private var activeChapter: StudyFlowChapter {
        guard !book.chapters.isEmpty else {
            return StudyFlowBook.empty(title: document.title).chapters[0]
        }
        return book.chapters[activeChapterIndex]
    }

    private var chapterExcerpts: [StudyExcerpt] {
        let ch = activeChapter
        return excerpts.filter { ex in
            if let cid = ex.chapterId, !cid.isEmpty {
                return cid == ch.id
            }
            return ex.pageIndex == ch.index
        }
    }

    private var chapterInkStrokes: [StudyInkStroke] {
        inkStrokes.filter { $0.pageIndex == activeChapterIndex }
    }

    public var body: some View {
        let palette = StudyPaperTonePalette.palette(for: paperTone)
        let fontScale = max(0.8, min(1.8, controller.zoomScale))

        ZStack(alignment: .top) {
            palette.backgroundColor
                .ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 16 * fontScale) {
                            chapterHeader(palette: palette, scale: fontScale)

                            if !chapterExcerpts.isEmpty {
                                chapterExcerptsRibbon(palette: palette)
                            }

                            ForEach(activeChapter.blocks) { block in
                                flowBlockRow(block: block, palette: palette, scale: fontScale)
                                    .id(block.id)
                            }

                            chapterFooterNavigation(palette: palette)
                                .padding(.top, 24)
                        }
                        .padding(.horizontal, 44)
                        .padding(.vertical, 32)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity)

                        if controller.interactionMode == .inkAnnotation || !chapterInkStrokes.isEmpty {
                            StudyInkCanvasOverlay(
                                documentId: document.id,
                                pageIndex: activeChapterIndex,
                                strokes: chapterInkStrokes,
                                isInteractive: controller.interactionMode == .inkAnnotation,
                                activeTool: controller.activeInkTool,
                                activeColorHex: controller.activeInkColorHex,
                                activeLineWidth: controller.activeInkLineWidth,
                                onAddStroke: onAddInkStroke,
                                onDeleteStroke: onDeleteInkStroke
                            )
                        }
                    }
                }
                .onChange(of: controller.pulseTarget?.id) { _, _ in
                    guard let pulse = controller.pulseTarget,
                          pulse.pageIndex == activeChapterIndex else { return }
                    if let quote = pulse.quoteText,
                       !quote.isEmpty,
                       let matchedBlock = activeChapter.blocks.first(where: {
                           $0.searchableText.localizedCaseInsensitiveContains(quote)
                       }) {
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(matchedBlock.id, anchor: .center)
                        }
                    } else if let first = activeChapter.blocks.first {
                        withAnimation(.easeInOut(duration: 0.24)) {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            }

            if !selectedQuoteDraft.isEmpty {
                floatingFlowSelectionBar(palette: palette)
                    .padding(.top, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func chapterHeader(palette: StudyPaperTonePalette, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(document.format.rawValue.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(accentColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(accentColor)

                Text("章节 \(activeChapterIndex + 1) / \(max(1, book.chapters.count))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.mutedForegroundColor)

                if let author = book.author, !author.isEmpty {
                    Text("· \(author)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.mutedForegroundColor)
                }
            }

            Text(activeChapter.title)
                .font(.system(size: 24 * scale, weight: .bold, design: .serif))
                .foregroundStyle(palette.foregroundColor)

            Rectangle()
                .fill(palette.borderColor)
                .frame(height: 0.5)
                .padding(.top, 4)
        }
    }

    private func chapterExcerptsRibbon(palette: StudyPaperTonePalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("本章摘录 \(chapterExcerpts.count)", systemImage: "highlighter")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.mutedForegroundColor)

                ForEach(chapterExcerpts) { ex in
                    let isSelected = ex.id == selectedExcerptId
                    let swatchColor = Color(studyHex: ex.colorHex)
                    Button {
                        onSelectExcerpt(ex)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 7, height: 7)
                            Text(ex.cardTitle.isEmpty ? StudyReaderClozeHelper.conciseCardTitle(from: ex.quoteText, maxCharacters: 26) : ex.cardTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                                .foregroundStyle(palette.foregroundColor)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(swatchColor.opacity(isSelected ? 0.26 : 0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? swatchColor : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func flowBlockRow(block: StudyFlowBlock, palette: StudyPaperTonePalette, scale: CGFloat) -> some View {
        let matchedExcerpts = chapterExcerpts.filter { ex in
            let q = ex.quoteText.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.count >= 2 && block.searchableText.localizedCaseInsensitiveContains(q)
        }
        let isPulseMatched: Bool = {
            guard let pulse = controller.pulseTarget,
                  pulse.pageIndex == activeChapterIndex else { return false }
            if let q = pulse.quoteText, !q.isEmpty {
                return block.searchableText.localizedCaseInsensitiveContains(q)
            }
            return block.index == 0
        }()

        VStack(alignment: .leading, spacing: 6) {
            switch block.kind {
            case .heading(let level, let text):
                let size: CGFloat = (level == 1 ? 21 : (level == 2 ? 18 : 16)) * scale
                StudySelectableFlowText(
                    text: text,
                    font: NSFont.systemFont(ofSize: size, weight: .bold),
                    textColor: palette.nsForegroundColor,
                    highlights: matchedExcerpts.map { ($0.quoteText, $0.colorHex) },
                    onTextSelected: { sel in
                        handleBlockTextSelection(sel, blockId: block.id)
                    }
                )
                .padding(.top, level == 1 ? 10 : 6)

            case .paragraph(let text):
                StudySelectableFlowText(
                    text: text,
                    font: NSFont.systemFont(ofSize: 15.5 * scale, weight: .regular),
                    textColor: palette.nsForegroundColor,
                    highlights: matchedExcerpts.map { ($0.quoteText, $0.colorHex) },
                    onTextSelected: { sel in
                        handleBlockTextSelection(sel, blockId: block.id)
                    }
                )

            case .blockquote(let text):
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(accentColor.opacity(0.75))
                        .frame(width: 3.5)
                    StudySelectableFlowText(
                        text: text,
                        font: NSFont.systemFont(ofSize: 15 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor.withAlphaComponent(0.88),
                        highlights: matchedExcerpts.map { ($0.quoteText, $0.colorHex) },
                        onTextSelected: { sel in
                            handleBlockTextSelection(sel, blockId: block.id)
                        }
                    )
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(palette.surfaceColor.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            case .codeBlock(let lang, let code):
                VStack(alignment: .leading, spacing: 6) {
                    if !lang.isEmpty {
                        Text(lang.uppercased())
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.mutedForegroundColor)
                    }
                    StudySelectableFlowText(
                        text: code,
                        font: NSFont.monospacedSystemFont(ofSize: 13 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor,
                        highlights: matchedExcerpts.map { ($0.quoteText, $0.colorHex) },
                        onTextSelected: { sel in
                            handleBlockTextSelection(sel, blockId: block.id)
                        }
                    )
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(palette.borderColor, lineWidth: 0.75)
                )

            case .listItem(let marker, let text, _):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(marker)
                        .font(.system(size: 14.5 * scale, weight: .semibold))
                        .foregroundStyle(accentColor)
                    StudySelectableFlowText(
                        text: text,
                        font: NSFont.systemFont(ofSize: 15.5 * scale, weight: .regular),
                        textColor: palette.nsForegroundColor,
                        highlights: matchedExcerpts.map { ($0.quoteText, $0.colorHex) },
                        onTextSelected: { sel in
                            handleBlockTextSelection(sel, blockId: block.id)
                        }
                    )
                }

            case .divider:
                Rectangle()
                    .fill(palette.borderColor)
                    .frame(height: 0.75)
                    .padding(.vertical, 8)
            }

            if !matchedExcerpts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(matchedExcerpts) { ex in
                        Button {
                            onSelectExcerpt(ex)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(ex.cardTitle.isEmpty ? "查看摘录卡" : ex.cardTitle)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Color(studyHex: ex.colorHex).opacity(0.20), in: Capsule())
                            .foregroundStyle(palette.foregroundColor)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, isPulseMatched ? 8 : 0)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isPulseMatched ? accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isPulseMatched ? accentColor : Color.clear, lineWidth: 1.5)
        )
        .animation(.easeInOut(duration: 0.25), value: isPulseMatched)
    }

    private func chapterFooterNavigation(palette: StudyPaperTonePalette) -> some View {
        HStack {
            Button {
                navigateChapter(to: activeChapterIndex - 1)
            } label: {
                Label("上一章", systemImage: "chevron.left")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.borderColor, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .disabled(activeChapterIndex <= 0)
            .opacity(activeChapterIndex <= 0 ? 0.45 : 1.0)
            .studyPointingHand(activeChapterIndex > 0)

            Spacer()

            Text("\(Int(( currentFlowProgress * 100 ).rounded()))% 已读")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.mutedForegroundColor)

            Spacer()

            Button {
                navigateChapter(to: activeChapterIndex + 1)
            } label: {
                HStack(spacing: 5) {
                    Text("下一章")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.surfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.borderColor, lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .disabled(activeChapterIndex + 1 >= book.chapters.count)
            .opacity(activeChapterIndex + 1 >= book.chapters.count ? 0.45 : 1.0)
            .studyPointingHand(activeChapterIndex + 1 < book.chapters.count)
        }
    }

    private var currentFlowProgress: Double {
        guard book.chapters.count > 1 else { return 1.0 }
        return Double(activeChapterIndex + 1) / Double(book.chapters.count)
    }

    private func navigateChapter(to nextIdx: Int) {
        let clamped = max(0, min(max(0, book.chapters.count - 1), nextIdx))
        selectedQuoteDraft = ""
        controller.goToPage(clamped)
        let progress = book.chapters.count > 1 ? Double(clamped + 1) / Double(book.chapters.count) : 1.0
        controller.readingProgress = progress
        onUpdateReadingPosition(clamped, progress)
    }

    private func handleBlockTextSelection(_ rawSelection: String, blockId: String) {
        let trimmed = rawSelection
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if controller.isAutoExcerptEnabled {
            emitFlowExcerpt(
                quote: trimmed,
                colorHex: controller.activeHighlightColorHex,
                createCloze: false,
                comment: ""
            )
        } else {
            withAnimation(StudyDesignTokens.microSpring) {
                selectedQuoteDraft = trimmed
                selectedBlockAnchorId = blockId
            }
        }
    }

    private func emitFlowExcerpt(quote: String, colorHex: String, createCloze: Bool, comment: String) {
        let draft = StudyExcerptDraft(
            kind: .text,
            pageIndex: activeChapterIndex,
            rect: nil,
            chapterId: activeChapter.id,
            quoteText: quote,
            cardTitle: StudyReaderClozeHelper.conciseCardTitle(from: quote),
            commentText: comment,
            colorHex: colorHex,
            annotationStyle: controller.activeAnnotationStyle,
            createClozeFlashcard: createCloze,
            clozeSourceText: createCloze ? StudyReaderClozeHelper.makeInstantCloze(from: quote) : nil
        )
        onCreateExcerpt(draft)
        withAnimation(StudyDesignTokens.microSpring) {
            selectedQuoteDraft = ""
            selectedBlockAnchorId = nil
            customCommentDraft = ""
            isCommentFieldVisible = false
        }
    }

    private func floatingFlowSelectionBar(palette: StudyPaperTonePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(StudyDesignTokens.highlightSwatches) { swatch in
                    let isCurrent = swatch.hex.caseInsensitiveCompare(controller.activeHighlightColorHex) == .orderedSame
                    Button {
                        controller.activeHighlightColorHex = swatch.hex
                        emitFlowExcerpt(
                            quote: selectedQuoteDraft,
                            colorHex: swatch.hex,
                            createCloze: false,
                            comment: customCommentDraft
                        )
                    } label: {
                        Circle()
                            .fill(swatch.color)
                            .frame(width: 17, height: 17)
                            .overlay(
                                Circle()
                                    .stroke(isCurrent ? StudyDesignTokens.primaryText : Color.black.opacity(0.15), lineWidth: isCurrent ? 2 : 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("用\(swatch.label)高亮并生成摘录卡")
                    .studyPointingHand()
                }

                StudyHairlineDivider(axis: .vertical)
                    .frame(height: 18)

                Button {
                    emitFlowExcerpt(
                        quote: selectedQuoteDraft,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: false,
                        comment: customCommentDraft
                    )
                } label: {
                    Label("建摘录卡", systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    emitFlowExcerpt(
                        quote: selectedQuoteDraft,
                        colorHex: controller.activeHighlightColorHex,
                        createCloze: true,
                        comment: customCommentDraft
                    )
                } label: {
                    Label("一键挖空 Cloze", systemImage: "rectangle.dashed")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        isCommentFieldVisible.toggle()
                    }
                } label: {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isCommentFieldVisible ? accentColor : StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("附加批注想法")
                .studyPointingHand()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(selectedQuoteDraft, forType: .string)
                    selectedQuoteDraft = ""
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("复制选中文本")
                .studyPointingHand()

                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        selectedQuoteDraft = ""
                        isCommentFieldVisible = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }

            if isCommentFieldVisible {
                HStack(spacing: 8) {
                    TextField("输入读书批注，回车创建卡片…", text: $customCommentDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onSubmit {
                            emitFlowExcerpt(
                                quote: selectedQuoteDraft,
                                colorHex: controller.activeHighlightColorHex,
                                createCloze: false,
                                comment: customCommentDraft
                            )
                        }

                    Button("保存") {
                        emitFlowExcerpt(
                            quote: selectedQuoteDraft,
                            colorHex: controller.activeHighlightColorHex,
                            createCloze: false,
                            comment: customCommentDraft
                        )
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(StudyDesignTokens.cardBackground)
                .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75)
        )
    }
}

// MARK: - AppKit NSTextView Wrapper Supporting Native Highlighting & Mouse-Up Selection Capture

private struct StudySelectableFlowText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let textColor: NSColor
    let highlights: [(quote: String, hex: String)]
    let onTextSelected: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTextSelected: onTextSelected)
    }

    func makeNSView(context: Context) -> StudyIntrinsicTextView {
        let tv = StudyIntrinsicTextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.textContainer?.widthTracksTextView = true
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.onMouseUpSelection = { selected in
            context.coordinator.onTextSelected(selected)
        }
        return tv
    }

    func updateNSView(_ nsView: StudyIntrinsicTextView, context: Context) {
        context.coordinator.onTextSelected = onTextSelected
        let attr = buildAttributedString()
        if nsView.attributedString() != attr {
            nsView.textStorage?.setAttributedString(attr)
            nsView.invalidateIntrinsicContentSize()
        }
    }

    private func buildAttributedString() -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 5
        let attributed = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraphStyle
            ]
        )
        let nsString = text as NSString
        for (quote, hex) in highlights {
            let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { continue }
            var searchRange = NSRange(location: 0, length: nsString.length)
            while searchRange.location < nsString.length {
                let found = nsString.range(
                    of: trimmed,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    range: searchRange
                )
                guard found.location != NSNotFound, found.length > 0 else { break }
                attributed.addAttribute(
                    .backgroundColor,
                    value: NSColor.fromStudyHex(hex, alpha: 0.34),
                    range: found
                )
                let nextLoc = found.location + found.length
                searchRange = NSRange(location: nextLoc, length: max(0, nsString.length - nextLoc))
            }
        }
        return attributed
    }

    final class Coordinator {
        var onTextSelected: (String) -> Void
        init(onTextSelected: @escaping (String) -> Void) {
            self.onTextSelected = onTextSelected
        }
    }
}

private final class StudyIntrinsicTextView: NSTextView {
    var onMouseUpSelection: ((String) -> Void)?

    override var intrinsicContentSize: NSSize {
        guard let layoutManager = layoutManager, let textContainer = textContainer else {
            return super.intrinsicContentSize
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(used.height + 2))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        invalidateIntrinsicContentSize()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage?.string as NSString? else { return }
        guard range.location + range.length <= storage.length else { return }
        let selected = storage.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        if !selected.isEmpty {
            onMouseUpSelection?(selected)
        }
    }
}
