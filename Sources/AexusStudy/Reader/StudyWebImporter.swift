import Foundation
import AexusCore

// MARK: - Readability-Style Web Article Extractor & Async Offline Web Importer

public struct StudyExtractedWebArticle: Equatable, Sendable {
    public let title: String
    public let byline: String?
    public let siteName: String?
    public let sourceURL: String?
    public let articleHTML: String
    public let intactHTML: String
    public let plainText: String
}

public enum StudyWebReadability {
    /// Extracts both a clean Reader-Mode article and a sanitized intact HTML snapshot, resolving relative URLs against `baseURL`.
    public static func extract(
        from rawHTML: String,
        baseURL: URL?,
        fallbackTitle: String
    ) -> StudyExtractedWebArticle {
        let title = extractTitle(from: rawHTML) ?? fallbackTitle
        let byline = StudyMultiFormatParser.extractMetaContent(in: rawHTML, name: "author")
            ?? StudyMultiFormatParser.extractMetaContent(in: rawHTML, name: "article:author")
        let siteName = StudyMultiFormatParser.extractMetaContent(in: rawHTML, name: "og:site_name")

        let bodyInner = StudyMultiFormatParser.extractHTMLBodyInner(rawHTML)
        let resolvedIntact = resolveRelativeURLs(
            in: StudyMultiFormatParser.sanitizeHTMLForReader(bodyInner),
            baseURL: baseURL
        )

        // Strip navigation / boilerplate chrome for clean Reader Mode
        let articleSource = selectPrimaryArticleContainer(in: resolvedIntact)
        let cleanArticle = stripWebBoilerplate(articleSource)
        let finalArticle = cleanArticle.trimmingCharacters(in: .whitespacesAndNewlines).count >= 80
            ? cleanArticle
            : resolvedIntact

        // Prepend clean article header if not already starting with <h1>
        let hasTopH1 = finalArticle.range(of: #"<h1\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        var composedArticle = ""
        if !hasTopH1 && !title.isEmpty {
            composedArticle += "<h1>\(StudyMultiFormatParser.escapeHTML(title))</h1>\n"
        }
        if let metaLine = buildBylineBar(byline: byline, siteName: siteName, sourceURL: baseURL?.absoluteString) {
            composedArticle += metaLine + "\n"
        }
        composedArticle += finalArticle

        let plainText = StudyMultiFormatParser.stripHTMLTagsToPlainText(composedArticle)
        return StudyExtractedWebArticle(
            title: title,
            byline: byline,
            siteName: siteName,
            sourceURL: baseURL?.absoluteString,
            articleHTML: composedArticle,
            intactHTML: resolvedIntact,
            plainText: plainText
        )
    }

    private static func buildBylineBar(byline: String?, siteName: String?, sourceURL: String?) -> String? {
        let host = sourceURL.flatMap(URL.init(string:))?.host
        var bits: [String] = []
        var seenLower: Set<String> = []

        func appendUnique(_ value: String?) {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return }
            let key = trimmed.lowercased()
            guard seenLower.insert(key).inserted else { return }
            bits.append(StudyMultiFormatParser.escapeHTML(trimmed))
        }

        if let siteName, !siteName.isEmpty,
           host == nil || siteName.caseInsensitiveCompare(host!) != .orderedSame {
            appendUnique(siteName)
        }
        appendUnique(byline)

        let linkHTML: String? = {
            guard let sourceURL, sourceURL.hasPrefix("http") else { return nil }
            let displayHost = host ?? sourceURL
            let safeURL = StudyMultiFormatParser.escapeHTML(sourceURL)
            let safeHost = StudyMultiFormatParser.escapeHTML(displayHost)
            return "<a href=\"\(safeURL)\" target=\"_blank\" rel=\"noopener\">\(safeHost)</a>"
        }()

        guard !bits.isEmpty || linkHTML != nil else { return nil }
        var segments: [String] = []
        if !bits.isEmpty {
            segments.append("<span>\(bits.joined(separator: " · "))</span>")
        }
        if let linkHTML {
            segments.append(linkHTML)
        }
        return "<div class=\"article-byline\">\(segments.joined(separator: " · "))</div>"
    }

    private static func extractTitle(from html: String) -> String? {
        if let ogTitle = StudyMultiFormatParser.extractMetaContent(in: html, name: "og:title"), !ogTitle.isEmpty {
            return ogTitle
        }
        if let regex = try? NSRegularExpression(pattern: #"<title\b[^>]*>([\s\S]*?)</title>"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) {
            let raw = (html as NSString).substring(with: match.range(at: 1))
            let clean = StudyMultiFormatParser.decodeHTMLEntities(raw)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        if let regex = try? NSRegularExpression(pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#, options: [.caseInsensitive]),
           let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) {
            let raw = (html as NSString).substring(with: match.range(at: 1))
            let clean = StudyMultiFormatParser.stripHTMLTagsToPlainText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        return nil
    }

    private static func selectPrimaryArticleContainer(in html: String) -> String {
        let candidates = [
            #"<article\b[^>]*>([\s\S]*?)</article>"#,
            #"<main\b[^>]*>([\s\S]*?)</main>"#,
            #"<div\b[^>]*(?:id|class)\s*=\s*["'][^"']*(?:article-content|post-content|entry-content|markdown-body|rich_media_content|story-body|main-content)[^"']*["'][^>]*>([\s\S]*?)</div>"#
        ]
        var bestTextScore = 0
        var bestHTML: String? = nil

        let ns = html as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for pattern in candidates {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: html, range: fullRange) {
                let inner = ns.substring(with: match.range(at: 1))
                let plain = StudyMultiFormatParser.stripHTMLTagsToPlainText(inner)
                let score = plain.count
                if score > bestTextScore && score >= 140 {
                    bestTextScore = score
                    bestHTML = inner
                }
            }
            if bestHTML != nil { break }
        }

        return bestHTML ?? html
    }

    private static func stripWebBoilerplate(_ html: String) -> String {
        var s = html
        // Remove structural chrome tags
        s = s.replacingOccurrences(
            of: #"<(nav|aside|footer|header|svg|canvas|button|input|select|textarea|dialog|template)\b[^>]*>[\s\S]*?</\1>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Remove common cookie/share/sidebar/ad containers
        s = s.replacingOccurrences(
            of: #"<div\b[^>]*(?:id|class)\s*=\s*["'][^"']*(?:sidebar|cookie|banner|advert|promo|newsletter|social-share|related-posts|comment-form|breadcrumb|navbar|menu-bar)[^"']*["'][^>]*>[\s\S]*?</div>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Strip distracting inline style attributes while preserving semantic layout
        s = s.replacingOccurrences(
            of: #"\sstyle\s*=\s*"[^"]*""#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        s = s.replacingOccurrences(
            of: #"\sstyle\s*=\s*'[^']*'"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return s
    }

    public static func resolveRelativeURLs(in html: String, baseURL: URL?) -> String {
        guard let baseURL, (baseURL.scheme == "http" || baseURL.scheme == "https") else {
            return html
        }
        guard let regex = try? NSRegularExpression(
            pattern: #"\b(src|href)\s*=\s*(["'])([^"']+)\2"#,
            options: [.caseInsensitive]
        ) else {
            return html
        }
        var output = html
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let attr = ns.substring(with: match.range(at: 1))
            let quote = ns.substring(with: match.range(at: 2))
            let value = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty || value.hasPrefix("#") || value.hasPrefix("data:") || value.hasPrefix("mailto:")
                || value.hasPrefix("javascript:") || value.hasPrefix("http://") || value.hasPrefix("https://") {
                continue
            }
            if let resolved = URL(string: value, relativeTo: baseURL)?.absoluteURL.absoluteString,
               let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: "\(attr)=\(quote)\(resolved)\(quote)")
            }
        }
        return output
    }
}

// MARK: - Async Offline Web Page Fetcher

public struct StudyFetchedWebSnapshot: Sendable {
    public let title: String
    public let sourceURL: String
    public let author: String?
    public let offlineHTML: String
}

public enum StudyWebImportError: LocalizedError, Sendable {
    case invalidURL
    case httpStatus(Int)
    case emptyContent
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L10n.t("请输入有效的 http:// 或 https:// 网页地址。", "Please enter a valid http:// or https:// URL.")
        case .httpStatus(let code):
            return L10n.t("网页服务器返回错误状态码 HTTP \(code)。", "Web server returned HTTP \(code).")
        case .emptyContent:
            return L10n.t("未能从该网页提取到可读的 HTML 内容。", "The web page returned no readable HTML content.")
        case .networkFailure(let message):
            return message
        }
    }
}

public enum StudyWebImporter {
    /// Normalizes a user-typed URL string (automatically prepending `https://` when omitted).
    public static func normalizedWebURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate: String
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            candidate = trimmed
        } else if trimmed.contains(".") && !trimmed.contains(" ") {
            candidate = "https://\(trimmed)"
        } else {
            return nil
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    /// Fetches a webpage off the main thread and packages an offline HTML document preserving `<base>` and metadata.
    public static func fetchWebPage(from rawURLString: String, customTitle: String? = nil) async throws -> StudyFetchedWebSnapshot {
        guard let url = normalizedWebURL(from: rawURLString) else {
            throw StudyWebImportError.invalidURL
        }

        return try await Task.detached(priority: .userInitiated) {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22)
            request.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await URLSession.shared.data(for: request)
            } catch {
                throw StudyWebImportError.networkFailure(error.localizedDescription)
            }

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw StudyWebImportError.httpStatus(http.statusCode)
            }

            let finalURL = response.url ?? url
            guard !data.isEmpty,
                  let rawHTML = StudyMultiFormatParser.decodeBestString(from: data, textEncodingName: response.textEncodingName),
                  !rawHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw StudyWebImportError.emptyContent
            }

            return packageOfflineSnapshot(rawHTML: rawHTML, sourceURL: finalURL, customTitle: customTitle)
        }.value
    }

    /// Packages raw HTML (from a URL fetch or user paste) into a clean self-contained offline HTML document.
    public static func packageOfflineSnapshot(
        rawHTML: String,
        sourceURL: URL?,
        customTitle: String?
    ) -> StudyFetchedWebSnapshot {
        let fallback = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostFallback = sourceURL?.host ?? "Web Page"
        let extracted = StudyWebReadability.extract(
            from: rawHTML,
            baseURL: sourceURL,
            fallbackTitle: (fallback?.isEmpty == false ? fallback! : hostFallback)
        )
        let resolvedTitle = (fallback?.isEmpty == false ? fallback! : extracted.title)
        let safeTitle = StudyMultiFormatParser.escapeHTML(resolvedTitle)
        let safeSource = sourceURL.map { StudyMultiFormatParser.escapeHTML($0.absoluteString) } ?? ""
        let baseTag = safeSource.isEmpty ? "" : "<base href=\"\(safeSource)\" />"
        let sourceMeta = safeSource.isEmpty ? "" : "<meta name=\"aexus:source-url\" content=\"\(safeSource)\" />"
        let authorMeta = extracted.byline.map { "<meta name=\"author\" content=\"\(StudyMultiFormatParser.escapeHTML($0))\" />" } ?? ""
        let siteNameMeta = extracted.siteName.map { "<meta property=\"og:site_name\" content=\"\(StudyMultiFormatParser.escapeHTML($0))\" />" } ?? ""

        let packaged = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="UTF-8" />
        <title>\(safeTitle)</title>
        \(baseTag)
        \(sourceMeta)
        \(authorMeta)
        \(siteNameMeta)
        </head>
        <body>
        \(extracted.intactHTML)
        </body>
        </html>
        """

        return StudyFetchedWebSnapshot(
            title: resolvedTitle,
            sourceURL: sourceURL?.absoluteString ?? "",
            author: extracted.byline,
            offlineHTML: packaged
        )
    }
}
