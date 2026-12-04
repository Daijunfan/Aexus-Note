import Foundation
import CoreGraphics

// MARK: - 1. Document Formats & Paper Tones

/// Supported literature formats in Super Reader / Study Studio.
public enum StudyDocumentFormat: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case pdf
    case epub
    case html
    case web
    case markdown
    case plainText
    case richText
    case image

    /// Backward-compatible alias for legacy `.text` callers and unit tests.
    public static let text: StudyDocumentFormat = .plainText

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        case .html: return "HTML"
        case .web: return L10n.t("网页", "Web")
        case .markdown: return "Markdown"
        case .plainText: return L10n.t("纯文本", "Plain Text")
        case .richText: return L10n.t("富文本", "Rich Text")
        case .image: return L10n.t("图片", "Image")
        }
    }

    public var badgeLabel: String {
        switch self {
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        case .html: return "HTML"
        case .web: return "WEB"
        case .markdown: return "MD"
        case .plainText: return "TXT"
        case .richText: return "DOC"
        case .image: return "IMG"
        }
    }

    public var systemImage: String {
        switch self {
        case .pdf: return "doc.richtext.fill"
        case .epub: return "book.closed.fill"
        case .html: return "safari"
        case .web: return "globe"
        case .markdown: return "doc.plaintext.fill"
        case .plainText: return "doc.text.fill"
        case .richText: return "doc.richtext"
        case .image: return "photo.fill"
        }
    }

    public var fileExtensions: [String] {
        switch self {
        case .pdf:
            return ["pdf"]
        case .epub:
            return ["epub"]
        case .html:
            return ["html", "htm", "xhtml", "mhtml", "webarchive"]
        case .web:
            return ["webloc", "url"]
        case .markdown:
            return ["md", "markdown", "mdown", "mkd", "mdx"]
        case .plainText:
            return [
                "txt", "text", "log", "csv", "tsv", "json", "yaml", "yml", "toml", "xml",
                "ini", "conf", "cfg", "env", "swift", "py", "js", "ts", "tsx", "jsx",
                "c", "cc", "cpp", "h", "hpp", "m", "mm", "java", "kt", "go", "rs",
                "rb", "php", "sh", "zsh", "bash", "sql", "css", "scss", "less", "tex", "rst", "org"
            ]
        case .richText:
            return ["rtf", "rtfd", "docx", "doc", "odt"]
        case .image:
            return ["png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "gif", "bmp", "svg"]
        }
    }

    /// All file extensions supported by Super Reader local file import and drag-and-drop.
    public static var allSupportedFileExtensions: [String] {
        allCases.flatMap(\.fileExtensions)
    }

    /// Whether this document renders as HTML / Web content (local HTML snapshot or saved Web URL).
    public var isWebBased: Bool {
        self == .html || self == .web
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStorageString(raw)
    }

    public static func fromStorageString(_ raw: String) -> StudyDocumentFormat {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "pdf":
            return .pdf
        case "epub":
            return .epub
        case "html", "htm", "xhtml", "mhtml", "webarchive":
            return .html
        case "web", "url", "webpage", "webloc":
            return .web
        case "markdown", "md", "mdown", "mkd", "mdx":
            return .markdown
        case "plaintext", "plain_text", "text", "txt", "plain", "code":
            return .plainText
        case "richtext", "rich_text", "rtf", "rtfd", "docx", "doc", "odt":
            return .richText
        case "image", "img", "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "gif", "bmp", "svg":
            return .image
        default:
            return .pdf
        }
    }

    /// Classifies a local file URL or remote `http`/`https` URL into a `StudyDocumentFormat`.
    public static func from(url: URL) -> StudyDocumentFormat {
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return .web
        }
        return from(fileExtension: url.pathExtension)
    }

    /// Classifies a file extension (with or without leading dot) into a `StudyDocumentFormat`.
    public static func from(fileExtension rawExt: String) -> StudyDocumentFormat {
        let ext = rawExt
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        switch ext {
        case "pdf":
            return .pdf
        case "epub":
            return .epub
        case "html", "htm", "xhtml", "mhtml", "webarchive":
            return .html
        case "webloc", "url":
            return .web
        case "md", "markdown", "mdown", "mkd", "mdx":
            return .markdown
        case "rtf", "rtfd", "docx", "doc", "odt":
            return .richText
        case "png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "gif", "bmp", "svg":
            return .image
        case "txt", "text", "log", "csv", "tsv", "json", "yaml", "yml", "toml", "xml",
             "ini", "conf", "cfg", "env", "swift", "py", "js", "ts", "tsx", "jsx",
             "c", "cc", "cpp", "h", "hpp", "m", "mm", "java", "kt", "go", "rs",
             "rb", "php", "sh", "zsh", "bash", "sql", "css", "scss", "less", "tex", "rst", "org":
            return .plainText
        default:
            return .pdf
        }
    }

    /// Classifies a MIME content type (e.g. `"text/html; charset=utf-8"`, `"application/pdf"`) into a `StudyDocumentFormat`.
    public static func from(mimeType rawMime: String) -> StudyDocumentFormat {
        let primary = rawMime
            .split(separator: ";", maxSplits: 1)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""

        switch primary {
        case "application/pdf", "application/x-pdf":
            return .pdf
        case "application/epub+zip", "application/epub":
            return .epub
        case "text/html", "application/xhtml+xml", "application/x-webarchive", "multipart/related":
            return .html
        case "text/markdown", "text/x-markdown", "application/markdown":
            return .markdown
        case "application/rtf", "text/rtf", "application/msword",
             "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
             "application/vnd.oasis.opendocument.text":
            return .richText
        case "application/json", "application/xml", "application/javascript",
             "application/x-javascript", "application/typescript", "application/yaml",
             "application/x-yaml", "application/toml", "application/x-sh", "application/sql":
            return .plainText
        default:
            if primary.hasPrefix("image/") {
                return .image
            }
            if primary.hasPrefix("text/") {
                return .plainText
            }
            return .plainText
        }
    }

    public static func infer(from url: URL) -> StudyDocumentFormat {
        from(url: url)
    }

    public static func infer(fromPath path: String) -> StudyDocumentFormat {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return .web
        }
        return from(fileExtension: (trimmed as NSString).pathExtension)
    }
}

/// Eye-comfort reading surface tone matching Apple Notes & MarginNote paper modes.
public enum StudyPaperTone: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case paper
    case sepia
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paper: return L10n.t("纯净纸白", "Light Paper")
        case .sepia: return L10n.t("护眼暖黄", "Warm Sepia")
        case .dark: return L10n.t("深色护眼", "Night Dark")
        }
    }

    public var shortName: String {
        switch self {
        case .paper: return L10n.t("纸白", "Paper")
        case .sepia: return L10n.t("暖纸", "Sepia")
        case .dark: return L10n.t("深色", "Dark")
        }
    }

    public var systemImage: String {
        switch self {
        case .paper: return "sun.max"
        case .sepia: return "book.pages"
        case .dark: return "moon.stars"
        }
    }

    public var backgroundHex: String {
        switch self {
        case .paper: return "#FFFFFF"
        case .sepia: return "#F6EFE2"
        case .dark: return "#1E1E1F"
        }
    }

    public var secondarySurfaceHex: String {
        switch self {
        case .paper: return "#F9F8F5"
        case .sepia: return "#EFE5D2"
        case .dark: return "#262628"
        }
    }

    public var primaryInkHex: String {
        switch self {
        case .paper: return "#1D1D1F"
        case .sepia: return "#3B2F23"
        case .dark: return "#ECECEF"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStorageString(raw)
    }

    public static func fromStorageString(_ raw: String) -> StudyPaperTone {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "paper", "pure", "original", "light": return .paper
        case "sepia", "warm", "green": return .sepia
        case "dark", "night": return .dark
        default: return .paper
        }
    }
}

// MARK: - 2. Normalized Geometry & Highlight Palette

/// Normalized [0, 1] top-left origin rectangle on a document page.
/// Resolution-independent across zoom scales and Retina backing factors.
public struct StudyNormalizedRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let zero = StudyNormalizedRect(x: 0, y: 0, width: 0, height: 0)
    public static let fullPage = StudyNormalizedRect(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }

    /// Clamps origin and size safely within the unit [0, 1] square.
    public var clamped: StudyNormalizedRect {
        let safeX = min(1.0, max(0.0, x.isFinite ? x : 0.0))
        let safeY = min(1.0, max(0.0, y.isFinite ? y : 0.0))
        let safeW = min(1.0 - safeX, max(0.0, width.isFinite ? width : 0.0))
        let safeH = min(1.0 - safeY, max(0.0, height.isFinite ? height : 0.0))
        return StudyNormalizedRect(x: safeX, y: safeY, width: safeW, height: safeH)
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    /// Projects normalized [0, 1] coordinates (top-left origin) into a SwiftUI/AppKit view container size.
    public func viewRect(in containerSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
        return CGRect(
            x: CGFloat(x) * containerSize.width,
            y: CGFloat(y) * containerSize.height,
            width: CGFloat(width) * containerSize.width,
            height: CGFloat(height) * containerSize.height
        )
    }

    /// Converts a top-left origin view rectangle into a normalized [0, 1] `StudyNormalizedRect`.
    public static func fromViewRect(_ rect: CGRect, in containerSize: CGSize) -> StudyNormalizedRect {
        guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let standardized = rect.standardized
        return StudyNormalizedRect(
            x: Double(standardized.minX / containerSize.width),
            y: Double(standardized.minY / containerSize.height),
            width: Double(standardized.width / containerSize.width),
            height: Double(standardized.height / containerSize.height)
        ).clamped
    }

    /// Projects normalized [0, 1] top-left coordinates into PDFKit page coordinates (bottom-left origin).
    public func pdfPageRect(in pageBounds: CGRect) -> CGRect {
        guard pageBounds.width > 0, pageBounds.height > 0 else { return .zero }
        let w = CGFloat(width) * pageBounds.width
        let h = CGFloat(height) * pageBounds.height
        let pdfX = pageBounds.minX + CGFloat(x) * pageBounds.width
        let pdfY = pageBounds.minY + (1.0 - CGFloat(y) - CGFloat(height)) * pageBounds.height
        return CGRect(x: pdfX, y: pdfY, width: w, height: h)
    }

    /// Converts a PDFKit page-space rectangle (bottom-left origin) into normalized [0, 1] top-left coordinates.
    public static func fromPDFPageRect(_ pdfRect: CGRect, in pageBounds: CGRect) -> StudyNormalizedRect {
        guard pageBounds.width > 0, pageBounds.height > 0 else { return .zero }
        let std = pdfRect.standardized
        let normX = Double((std.minX - pageBounds.minX) / pageBounds.width)
        let normW = Double(std.width / pageBounds.width)
        let normH = Double(std.height / pageBounds.height)
        let normY = Double(1.0 - ((std.maxY - pageBounds.minY) / pageBounds.height))
        return StudyNormalizedRect(x: normX, y: normY, width: normW, height: normH).clamped
    }

    public func intersects(_ other: StudyNormalizedRect) -> Bool {
        cgRect.intersects(other.cgRect)
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= maxX && py >= y && py <= maxY
    }
}

/// Curated MarginNote + Apple Notes Sequoia 8-color highlight palette.
public enum StudyHighlightPalette {
    public static let defaultHex = "#FFD60A"

    public struct Swatch: Identifiable, Equatable, Hashable, Sendable {
        public var id: String { hex }
        public let name: String
        public let localizedName: String
        public let hex: String

        public init(name: String, localizedName: String, hex: String) {
            self.name = name
            self.localizedName = localizedName
            self.hex = hex
        }
    }

    public static let swatches: [Swatch] = [
        Swatch(name: "Yellow", localizedName: "明黄", hex: "#FFD60A"),
        Swatch(name: "Green", localizedName: "翠绿", hex: "#34C759"),
        Swatch(name: "Blue", localizedName: "晴蓝", hex: "#007AFF"),
        Swatch(name: "Pink", localizedName: "樱粉", hex: "#FF2D55"),
        Swatch(name: "Purple", localizedName: "薰紫", hex: "#AF52DE"),
        Swatch(name: "Orange", localizedName: "暖橙", hex: "#FF9500"),
        Swatch(name: "Red", localizedName: "绯红", hex: "#FF3B30"),
        Swatch(name: "Mint", localizedName: "青碧", hex: "#00C7BE")
    ]

    public static var allHexes: [String] {
        swatches.map(\.hex)
    }

    public static func normalizedOutlineHex(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return defaultHex }
        if raw.caseInsensitiveCompare("teal") == .orderedSame { return "#00C7BE" }
        if let named = swatches.first(where: {
            $0.name != "Mint" && $0.name.caseInsensitiveCompare(raw) == .orderedSame
        }) { return named.hex }
        let withHash = raw.hasPrefix("#") ? raw.uppercased() : "#\(raw.uppercased())"
        let bits = withHash.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        return [3, 6, 8].contains(bits.count) && Scanner(string: bits).scanHexInt64(&value) ? withHash : defaultHex
    }

    public static func normalizedHex(_ raw: String?) -> String {
        guard let raw else { return defaultHex }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return defaultHex }
        switch trimmed.lowercased() {
        case "yellow": return "#FFD60A"
        case "green": return "#34C759"
        case "blue": return "#007AFF"
        case "pink": return "#FF2D55"
        case "purple": return "#AF52DE"
        case "orange": return "#FF9500"
        case "red": return "#FF3B30"
        case "teal", "mint", "cyan": return "#00C7BE"
        default:
            return trimmed.hasPrefix("#") ? trimmed.uppercased() : "#\(trimmed.uppercased())"
        }
    }
}

// MARK: - 3. Study Document & Structured Metadata

/// Bookmark entry stored inside `StudyDocumentMetadata`.
public struct StudyBookmark: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var pageIndex: Int
    public var chapterId: String?
    public var label: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        chapterId: String? = nil,
        label: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.pageIndex = max(0, pageIndex)
        self.chapterId = chapterId
        self.label = label
        self.createdAt = createdAt
    }
}

/// Extensible JSON metadata persisted in `study_documents.metadata_json`.
public struct StudyDocumentMetadata: Codable, Equatable, Hashable, Sendable {
    public var author: String?
    public var publisher: String?
    public var summary: String?
    public var bookmarks: [StudyBookmark]
    public var tags: [String]
    public var customValues: [String: String]
    public var sourceURL: String?
    public var fileExtension: String?

    public init(
        author: String? = nil,
        publisher: String? = nil,
        summary: String? = nil,
        bookmarks: [StudyBookmark] = [],
        tags: [String] = [],
        customValues: [String: String] = [:],
        sourceURL: String? = nil,
        fileExtension: String? = nil
    ) {
        self.author = author
        self.publisher = publisher
        self.summary = summary
        self.bookmarks = bookmarks
        self.tags = tags
        self.customValues = customValues
        self.sourceURL = sourceURL
        self.fileExtension = fileExtension
    }

    private enum CodingKeys: String, CodingKey {
        case author, publisher, summary, bookmarks, tags, customValues, sourceURL, fileExtension
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.author = try c.decodeIfPresent(String.self, forKey: .author)
        self.publisher = try c.decodeIfPresent(String.self, forKey: .publisher)
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary)
        self.bookmarks = try c.decodeIfPresent([StudyBookmark].self, forKey: .bookmarks) ?? []
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.customValues = try c.decodeIfPresent([String: String].self, forKey: .customValues) ?? [:]
        self.sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL)
        self.fileExtension = try c.decodeIfPresent(String.self, forKey: .fileExtension)
    }
}

/// Primary literature record in `study_documents`.
public struct StudyDocument: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var filePath: String
    public var format: StudyDocumentFormat
    public var pageCount: Int
    public var currentPage: Int
    public var readingProgress: Double
    public var paperTone: StudyPaperTone
    public var folderId: UUID?
    public var linkedMindmapId: UUID?
    public var linkedNoteId: UUID?
    public var metadataJSON: String
    public var sourceURL: String?
    public var fileExtension: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        filePath: String,
        format: StudyDocumentFormat? = nil,
        pageCount: Int = 1,
        currentPage: Int = 0,
        readingProgress: Double = 0.0,
        paperTone: StudyPaperTone = .paper,
        folderId: UUID? = nil,
        linkedMindmapId: UUID? = nil,
        linkedNoteId: UUID? = nil,
        metadataJSON: String = "{}",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        sourceURL: String? = nil,
        fileExtension: String? = nil
    ) {
        self.id = id
        self.title = title
        self.filePath = filePath
        self.format = format ?? StudyDocumentFormat.infer(fromPath: filePath)
        self.pageCount = max(1, pageCount)
        self.currentPage = max(0, currentPage)
        self.readingProgress = min(1.0, max(0.0, readingProgress.isFinite ? readingProgress : 0.0))
        self.paperTone = paperTone
        self.folderId = folderId
        self.linkedMindmapId = linkedMindmapId
        self.linkedNoteId = linkedNoteId
        self.metadataJSON = metadataJSON.isEmpty ? "{}" : metadataJSON
        let normalizedSource = sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceURL = (normalizedSource?.isEmpty == false) ? normalizedSource : nil
        let rawExt = fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        if let rawExt, !rawExt.isEmpty {
            self.fileExtension = rawExt
        } else {
            let inferredExt = (filePath as NSString).pathExtension.lowercased()
            self.fileExtension = inferredExt.isEmpty ? nil : inferredExt
        }
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, filePath, format, pageCount, currentPage, readingProgress
        case paperTone, folderId, linkedMindmapId, linkedNoteId, metadataJSON
        case sourceURL, fileExtension, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let path = try c.decode(String.self, forKey: .filePath)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.title = try c.decode(String.self, forKey: .title)
        self.filePath = path
        self.format = try c.decodeIfPresent(StudyDocumentFormat.self, forKey: .format) ?? StudyDocumentFormat.infer(fromPath: path)
        self.pageCount = max(1, try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1)
        self.currentPage = max(0, try c.decodeIfPresent(Int.self, forKey: .currentPage) ?? 0)
        let rawProgress = try c.decodeIfPresent(Double.self, forKey: .readingProgress) ?? 0.0
        self.readingProgress = min(1.0, max(0.0, rawProgress.isFinite ? rawProgress : 0.0))
        self.paperTone = try c.decodeIfPresent(StudyPaperTone.self, forKey: .paperTone) ?? .paper
        self.folderId = try c.decodeIfPresent(UUID.self, forKey: .folderId)
        self.linkedMindmapId = try c.decodeIfPresent(UUID.self, forKey: .linkedMindmapId)
        self.linkedNoteId = try c.decodeIfPresent(UUID.self, forKey: .linkedNoteId)
        let rawMetaJSON = try c.decodeIfPresent(String.self, forKey: .metadataJSON) ?? "{}"
        self.metadataJSON = rawMetaJSON.isEmpty ? "{}" : rawMetaJSON
        let decodedMeta: StudyDocumentMetadata = {
            guard let data = rawMetaJSON.data(using: .utf8),
                  let parsed = try? Self.makeJSONDecoder().decode(StudyDocumentMetadata.self, from: data) else {
                return StudyDocumentMetadata()
            }
            return parsed
        }()
        let decodedSource = try c.decodeIfPresent(String.self, forKey: .sourceURL)
        self.sourceURL = decodedSource ?? decodedMeta.sourceURL
        let decodedExt = try c.decodeIfPresent(String.self, forKey: .fileExtension)
        if let decodedExt, !decodedExt.isEmpty {
            self.fileExtension = decodedExt
        } else if let metaExt = decodedMeta.fileExtension, !metaExt.isEmpty {
            self.fileExtension = metaExt
        } else {
            let inferred = (path as NSString).pathExtension.lowercased()
            self.fileExtension = inferred.isEmpty ? nil : inferred
        }
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public var fileURL: URL {
        URL(fileURLWithPath: filePath)
    }

    /// Clean origin host (e.g. `"arxiv.org"`) extracted from `sourceURL` for Web imports.
    public var sourceDomain: String? {
        guard let raw = (sourceURL ?? metadata.sourceURL)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let host = URL(string: raw)?.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Normalized lowercase file extension (without leading dot), preferring explicit `fileExtension` then `filePath`.
    public var resolvedFileExtension: String? {
        if let ext = fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(),
           !ext.isEmpty {
            return ext
        }
        if let ext = metadata.fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased(),
           !ext.isEmpty {
            return ext
        }
        let pathExt = (filePath as NSString).pathExtension.lowercased()
        return pathExt.isEmpty ? nil : pathExt
    }

    public var clampedProgress: Double {
        min(1.0, max(0.0, readingProgress.isFinite ? readingProgress : 0.0))
    }

    public var progressPercentage: Int {
        Int((clampedProgress * 100.0).rounded())
    }

    public var progressBadgeText: String {
        "\(progressPercentage)%"
    }

    public var metadata: StudyDocumentMetadata {
        get {
            guard let data = metadataJSON.data(using: .utf8),
                  let decoded = try? Self.makeJSONDecoder().decode(StudyDocumentMetadata.self, from: data) else {
                return StudyDocumentMetadata()
            }
            return decoded
        }
        set {
            if let data = try? Self.makeJSONEncoder().encode(newValue),
               let json = String(data: data, encoding: .utf8) {
                metadataJSON = json
            }
        }
    }

    private static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

// MARK: - 4. Study Excerpts & Hierarchical Cards

/// Kind of study card / annotation stored in `study_excerpts`.
public enum StudyExcerptKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case text
    case underline
    case strikethrough
    case box
    case rectSnapshot
    case noteCard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: return "Text Excerpt"
        case .underline: return "Underlined Excerpt"
        case .strikethrough: return "Struck Excerpt"
        case .box: return "Boxed Excerpt"
        case .rectSnapshot: return "Area Snapshot"
        case .noteCard: return "Note Card"
        }
    }

    public var systemImage: String {
        switch self {
        case .text: return "highlighter"
        case .underline: return "underline"
        case .strikethrough: return "strikethrough"
        case .box: return "rectangle.dashed"
        case .rectSnapshot: return "viewfinder.rectangular"
        case .noteCard: return "note.text"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStorageString(raw)
    }

    public static func fromStorageString(_ raw: String) -> StudyExcerptKind {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "underline": return .underline
        case "strikethrough": return .strikethrough
        case "box": return .box
        case "rectSnapshot", "rect_snapshot", "image", "snapshot": return .rectSnapshot
        case "noteCard", "note_card", "note": return .noteCard
        default: return .text
        }
    }
}

/// MarginNote-style excerpt & hierarchical outline card persisted in `study_excerpts`.
public struct StudyExcerpt: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var documentId: UUID
    public var parentId: UUID?
    public var kind: StudyExcerptKind
    public var pageIndex: Int
    public var rect: StudyNormalizedRect?
    public var chapterId: String?
    public var quoteText: String
    public var cardTitle: String
    public var commentText: String
    public var colorHex: String
    public var tags: [String]
    public var snapshotImagePath: String?
    public var sortOrder: Int
    public var isCollapsed: Bool
    public var linkedNoteId: UUID?
    public var linkedMindmapNodeId: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        documentId: UUID,
        parentId: UUID? = nil,
        kind: StudyExcerptKind = .text,
        pageIndex: Int = 0,
        rect: StudyNormalizedRect? = nil,
        chapterId: String? = nil,
        quoteText: String = "",
        cardTitle: String = "",
        commentText: String = "",
        colorHex: String = StudyHighlightPalette.defaultHex,
        tags: [String] = [],
        snapshotImagePath: String? = nil,
        sortOrder: Int = 0,
        isCollapsed: Bool = false,
        linkedNoteId: UUID? = nil,
        linkedMindmapNodeId: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.documentId = documentId
        self.parentId = parentId
        self.kind = kind
        self.pageIndex = max(0, pageIndex)
        self.rect = rect
        self.chapterId = chapterId
        self.quoteText = quoteText
        self.cardTitle = cardTitle
        self.commentText = commentText
        self.colorHex = StudyHighlightPalette.normalizedHex(colorHex)
        self.tags = Self.normalizeTags(tags)
        self.snapshotImagePath = snapshotImagePath
        self.sortOrder = sortOrder
        self.isCollapsed = isCollapsed
        self.linkedNoteId = linkedNoteId
        self.linkedMindmapNodeId = linkedMindmapNodeId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Resolved 1-based page number for UI badges (e.g. `P.1`).
    public var pageNumber: Int {
        max(1, pageIndex + 1)
    }

    public var pageBadgeText: String {
        "P.\(pageNumber)"
    }

    /// Clean display title falling back from `cardTitle` -> `quoteText` -> `commentText`.
    public var displayTitle: String {
        let trimmedTitle = cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { return trimmedTitle }

        let firstQuoteLine = quoteText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        if !firstQuoteLine.isEmpty {
            return firstQuoteLine.count > 72 ? String(firstQuoteLine.prefix(72)) + "…" : firstQuoteLine
        }

        let firstCommentLine = commentText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
        if !firstCommentLine.isEmpty {
            return firstCommentLine.count > 72 ? String(firstCommentLine.prefix(72)) + "…" : firstCommentLine
        }

        return kind == .rectSnapshot ? "Snapshot Excerpt (\(pageBadgeText))" : "Untitled Excerpt"
    }

    /// Deduplicates and trims tag strings while preserving insertion order.
    public static func normalizeTags(_ rawTags: [String]) -> [String] {
        var seen = Set<String>()
        var output: [String] = []
        for raw in rawTags {
            let clean = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let key = clean.lowercased()
            if seen.insert(key).inserted {
                output.append(clean)
            }
        }
        return output
    }
}

/// Atomic tree order/parent/collapse patch payload for `StudyRepository.reorderExcerpts`.
public struct StudyExcerptOrderUpdate: Equatable, Hashable, Sendable {
    public let id: UUID
    public let parentId: UUID?
    public let sortOrder: Int
    public let isCollapsed: Bool?

    public init(
        id: UUID,
        parentId: UUID?,
        sortOrder: Int,
        isCollapsed: Bool? = nil
    ) {
        self.id = id
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.isCollapsed = isCollapsed
    }
}

// MARK: - 5. Pressure-Sensitive Ink Annotations

/// Ink tool mode for page-level freehand annotations in `study_ink_strokes`.
public enum StudyInkTool: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case pen
    case highlighter
    case eraser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlighter"
        case .eraser: return "Eraser"
        }
    }

    public var systemImage: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        }
    }

    public var defaultLineWidth: Double {
        switch self {
        case .pen: return 2.5
        case .highlighter: return 14.0
        case .eraser: return 18.0
        }
    }

    public var defaultOpacity: Double {
        switch self {
        case .pen: return 1.0
        case .highlighter: return 0.36
        case .eraser: return 1.0
        }
    }

    public static func fromStorageString(_ raw: String) -> StudyInkTool {
        StudyInkTool(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .pen
    }
}

/// Normalized [0, 1] page-space stroke sample with force-touch / stylus pressure.
public struct StudyInkPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var pressure: Double
    public var timestamp: TimeInterval

    public init(
        x: Double,
        y: Double,
        pressure: Double = 0.5,
        timestamp: TimeInterval = 0
    ) {
        self.x = x
        self.y = y
        self.pressure = min(1.0, max(0.0, pressure.isFinite ? pressure : 0.5))
        self.timestamp = timestamp.isFinite ? timestamp : 0
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, pressure, timestamp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.x = try c.decode(Double.self, forKey: .x)
        self.y = try c.decode(Double.self, forKey: .y)
        let rawPressure = try c.decodeIfPresent(Double.self, forKey: .pressure) ?? 0.5
        self.pressure = min(1.0, max(0.0, rawPressure.isFinite ? rawPressure : 0.5))
        let rawTimestamp = try c.decodeIfPresent(TimeInterval.self, forKey: .timestamp) ?? 0
        self.timestamp = rawTimestamp.isFinite ? rawTimestamp : 0
    }
}

/// Freehand vector stroke persisted per page in `study_ink_strokes`.
public struct StudyInkStroke: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var documentId: UUID
    public var pageIndex: Int
    public var tool: StudyInkTool
    public var colorHex: String
    public var lineWidth: Double
    public var opacity: Double
    public var points: [StudyInkPoint]
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        documentId: UUID,
        pageIndex: Int = 0,
        tool: StudyInkTool = .pen,
        colorHex: String = "#FF3B30",
        lineWidth: Double? = nil,
        opacity: Double? = nil,
        points: [StudyInkPoint] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.documentId = documentId
        self.pageIndex = max(0, pageIndex)
        self.tool = tool
        self.colorHex = colorHex.hasPrefix("#") ? colorHex : "#\(colorHex)"
        self.lineWidth = max(0.5, lineWidth ?? tool.defaultLineWidth)
        self.opacity = min(1.0, max(0.05, opacity ?? tool.defaultOpacity))
        self.points = points
        self.createdAt = createdAt
    }

    /// Axis-aligned bounding box in normalized [0, 1] page coordinates for fast eraser hit-testing.
    public var boundingBox: StudyNormalizedRect? {
        guard let first = points.first else { return nil }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for pt in points.dropFirst() {
            if pt.x < minX { minX = pt.x }
            if pt.x > maxX { maxX = pt.x }
            if pt.y < minY { minY = pt.y }
            if pt.y > maxY { maxY = pt.y }
        }
        return StudyNormalizedRect(
            x: minX,
            y: minY,
            width: max(0.0001, maxX - minX),
            height: max(0.0001, maxY - minY)
        )
    }
}

// MARK: - 6. FSRS Spaced-Repetition Flashcard Models

/// FSRS memory state lifecycle persisted in `study_flashcards.state`.
public enum FlashcardState: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case new
    case learning
    case review
    case relearning

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .new: return "New"
        case .learning: return "Learning"
        case .review: return "Review"
        case .relearning: return "Relearning"
        }
    }

    public var localizedLabel: String {
        switch self {
        case .new: return "新卡片"
        case .learning: return "学习中"
        case .review: return "巩固中"
        case .relearning: return "重学中"
        }
    }

    public var badgeColorHex: String {
        switch self {
        case .new: return "#007AFF"
        case .learning: return "#FF9500"
        case .review: return "#34C759"
        case .relearning: return "#FF3B30"
        }
    }

    public static func fromStorageString(_ raw: String) -> FlashcardState {
        FlashcardState(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .new
    }
}

/// Four-point FSRS recall grade (`1: Again`, `2: Hard`, `3: Good`, `4: Easy`).
public enum FlashcardRating: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case again
    case hard
    case good
    case easy

    public var id: String { rawValue }

    /// Standard FSRS numeric grade `G in {1, 2, 3, 4}`.
    public var gradeValue: Int {
        switch self {
        case .again: return 1
        case .hard: return 2
        case .good: return 3
        case .easy: return 4
        }
    }

    public init?(gradeValue: Int) {
        switch gradeValue {
        case 1: self = .again
        case 2: self = .hard
        case 3: self = .good
        case 4: self = .easy
        default: return nil
        }
    }

    public var shortcutKey: Character {
        switch self {
        case .again: return "1"
        case .hard: return "2"
        case .good: return "3"
        case .easy: return "4"
        }
    }

    public var shortcutLabel: String {
        String(shortcutKey)
    }

    public var displayName: String {
        switch self {
        case .again: return "Again"
        case .hard: return "Hard"
        case .good: return "Good"
        case .easy: return "Easy"
        }
    }

    public var localizedSubtitle: String {
        switch self {
        case .again: return "重来"
        case .hard: return "困难"
        case .good: return "良好"
        case .easy: return "简单"
        }
    }

    public var accentHex: String {
        switch self {
        case .again: return "#FF3B30"
        case .hard: return "#FF9500"
        case .good: return "#34C759"
        case .easy: return "#007AFF"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self),
           let parsed = FlashcardRating(rawValue: str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
            self = parsed
            return
        }
        if let num = try? container.decode(Int.self),
           let parsed = FlashcardRating(gradeValue: num) {
            self = parsed
            return
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid FlashcardRating")
    }
}

/// Spaced-repetition flashcard persisted in `study_flashcards`.
public struct StudyFlashcard: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var documentId: UUID?
    public var excerptId: UUID?
    public var front: String
    public var back: String
    public var clozeSource: String?
    public var deckName: String
    public var state: FlashcardState
    public var stability: Double
    public var difficulty: Double
    public var elapsedDays: Double
    public var scheduledDays: Double
    public var reps: Int
    public var lapses: Int
    public var dueAt: Date
    public var lastReviewAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        documentId: UUID? = nil,
        excerptId: UUID? = nil,
        front: String,
        back: String,
        clozeSource: String? = nil,
        deckName: String = "Default",
        state: FlashcardState = .new,
        stability: Double = 0.0,
        difficulty: Double = 5.0,
        elapsedDays: Double = 0.0,
        scheduledDays: Double = 0.0,
        reps: Int = 0,
        lapses: Int = 0,
        dueAt: Date = Date(),
        lastReviewAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.documentId = documentId
        self.excerptId = excerptId
        self.front = front
        self.back = back
        self.clozeSource = clozeSource
        let cleanDeck = deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.deckName = cleanDeck.isEmpty ? "Default" : cleanDeck
        self.state = state
        self.stability = max(0.0, stability.isFinite ? stability : 0.0)
        self.difficulty = min(10.0, max(1.0, difficulty.isFinite ? difficulty : 5.0))
        self.elapsedDays = max(0.0, elapsedDays.isFinite ? elapsedDays : 0.0)
        self.scheduledDays = max(0.0, scheduledDays.isFinite ? scheduledDays : 0.0)
        self.reps = max(0, reps)
        self.lapses = max(0, lapses)
        self.dueAt = dueAt
        self.lastReviewAt = lastReviewAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func isDue(asOf date: Date = Date()) -> Bool {
        dueAt <= date
    }

    public var hasClozeMarkup: Bool {
        if let clozeSource, clozeSource.contains("{{") && clozeSource.contains("}}") {
            return true
        }
        return front.contains("{{") && front.contains("}}")
    }
}

/// Per-deck summary statistics for sidebar badges and deck switchers.
public struct StudyDeckSummary: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { deckName }
    public let deckName: String
    public let totalCount: Int
    public let dueCount: Int
    public let newCount: Int
    public let learningCount: Int
    public let reviewCount: Int

    public init(
        deckName: String,
        totalCount: Int,
        dueCount: Int,
        newCount: Int,
        learningCount: Int,
        reviewCount: Int
    ) {
        self.deckName = deckName
        self.totalCount = totalCount
        self.dueCount = dueCount
        self.newCount = newCount
        self.learningCount = learningCount
        self.reviewCount = reviewCount
    }
}

/// Aggregated mastery distribution for the FSRS Review Studio header bar.
public struct FlashcardMasteryBreakdown: Equatable, Hashable, Sendable {
    public let totalCount: Int
    public let dueCount: Int
    public let newCount: Int
    public let learningCount: Int
    public let reviewCount: Int
    public let relearningCount: Int
    public let matureCount: Int

    public static let empty = FlashcardMasteryBreakdown(
        totalCount: 0,
        dueCount: 0,
        newCount: 0,
        learningCount: 0,
        reviewCount: 0,
        relearningCount: 0,
        matureCount: 0
    )

    public init(
        totalCount: Int,
        dueCount: Int,
        newCount: Int,
        learningCount: Int,
        reviewCount: Int,
        relearningCount: Int,
        matureCount: Int
    ) {
        self.totalCount = totalCount
        self.dueCount = dueCount
        self.newCount = newCount
        self.learningCount = learningCount
        self.reviewCount = reviewCount
        self.relearningCount = relearningCount
        self.matureCount = matureCount
    }

    public init(cards: [StudyFlashcard], asOf now: Date = Date()) {
        var due = 0
        var newC = 0
        var learningC = 0
        var reviewC = 0
        var relearningC = 0
        var matureC = 0
        for card in cards {
            if card.dueAt <= now { due += 1 }
            switch card.state {
            case .new:
                newC += 1
            case .learning:
                learningC += 1
            case .review:
                reviewC += 1
                if card.stability >= 21.0 {
                    matureC += 1
                }
            case .relearning:
                relearningC += 1
            }
        }
        self.init(
            totalCount: cards.count,
            dueCount: due,
            newCount: newC,
            learningCount: learningC,
            reviewCount: reviewC,
            relearningCount: relearningC,
            matureCount: matureC
        )
    }

    public var masteryFraction: Double {
        guard totalCount > 0 else { return 0.0 }
        return Double(reviewCount) / Double(totalCount)
    }
}
