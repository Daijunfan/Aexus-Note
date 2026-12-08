import Foundation
import WebKit
import os
import AexusCore

/// Thread-safe custom `WKURLSchemeHandler` serving the complete offline `jgraph/drawio` v32.7.4 webapp
/// over `aexus-drawio://app/...` with HTTP 200 status codes, symlink-resolved path-traversal guards,
/// memory-mapped I/O, repo-dev live `Resources/drawio-bridge/` overlay resolution, `HEAD` empty-body compliance,
/// offline CSP, and atomic `WKURLSchemeTask` stop-tracking to prevent WebKit C++ crashes.
public final class DrawioSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    public static let scheme = "aexus-drawio"
    public static let host = "app"

    public let webappRootURL: URL?
    public let bridgeOverrideRootURL: URL?
    private let activeTasks = OSAllocatedUnfairLock(initialState: Set<ObjectIdentifier>())
    private let ioQueue = DispatchQueue(
        label: "com.aexus.notes.drawio-scheme-io",
        qos: .userInteractive,
        attributes: .concurrent
    )

    private static let mimeTypes: [String: String] = [
        "html": "text/html; charset=utf-8",
        "htm": "text/html; charset=utf-8",
        "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8",
        "cjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "map": "application/json; charset=utf-8",
        "xml": "application/xml; charset=utf-8",
        "drawio": "application/xml; charset=utf-8",
        "txt": "text/plain; charset=utf-8",
        "properties": "text/plain; charset=utf-8",
        "svg": "image/svg+xml",
        "svgz": "image/svg+xml",
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "ico": "image/x-icon",
        "cur": "image/x-icon",
        "woff2": "font/woff2",
        "woff": "font/woff",
        "ttf": "font/ttf",
        "otf": "font/otf",
        "wasm": "application/wasm",
        "pdf": "application/pdf"
    ]

    private static let bridgeConfigFilenames: [String: String] = [
        "index.html": "index.html",
        "js/PreConfig.js": "PreConfig.js",
        "js/PostConfig.js": "PostConfig.js",
        "js/bootstrap.js": "bootstrap.js"
    ]

    private static let offlineCSP = [
        "default-src 'self' aexus-drawio: data: blob:",
        "script-src 'self' aexus-drawio: 'unsafe-inline' 'unsafe-eval' blob:",
        "style-src 'self' aexus-drawio: 'unsafe-inline' data: blob:",
        "img-src 'self' aexus-drawio: data: blob:",
        "font-src 'self' aexus-drawio: data: blob:",
        "worker-src 'self' aexus-drawio: blob:",
        "connect-src 'self' aexus-drawio: data: blob:",
        "frame-src 'self' aexus-drawio: about: blob:"
    ].joined(separator: "; ")

    public init(explicitRootURL: URL? = nil) {
        let resolvedWebapp = (explicitRootURL ?? Self.resolveWebappRootURL())?
            .resolvingSymlinksInPath()
            .standardizedFileURL
        self.webappRootURL = resolvedWebapp
        self.bridgeOverrideRootURL = Self.resolveBridgeOverrideRootURL(
            webappRootURL: resolvedWebapp,
            hasExplicitRoot: explicitRootURL != nil
        )
        super.init()
    }

    public static func resolveWebappRootURL() -> URL? {
        let fm = FileManager.default

        // 1. Packaged Aexus Notes.app/Contents/Resources/drawio-webapp
        if let bundleRes = Bundle.main.resourceURL?.appendingPathComponent("drawio-webapp", isDirectory: true),
           fm.fileExists(atPath: bundleRes.appendingPathComponent("index.html").path) {
            return bundleRes
        }

        // 2. Explicit environment override
        if let envDir = ProcessInfo.processInfo.environment["AEXUS_DRAWIO_WEBAPP_DIR"], !envDir.isEmpty {
            let envURL = URL(fileURLWithPath: envDir, isDirectory: true)
            if fm.fileExists(atPath: envURL.appendingPathComponent("index.html").path) {
                return envURL
            }
        }

        // 3. Development repository Resources/drawio-webapp (for swift test / debug runs)
        let sourceFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceFileURL
            .deletingLastPathComponent() // Sources/AexusGraph
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Repo root
        let devWebapp = repoRoot.appendingPathComponent("Resources/drawio-webapp", isDirectory: true)
        if fm.fileExists(atPath: devWebapp.appendingPathComponent("index.html").path) {
            return devWebapp
        }

        return nil
    }

    private static func resolveBridgeOverrideRootURL(webappRootURL: URL?, hasExplicitRoot: Bool) -> URL? {
        guard let webappRootURL else { return nil }
        let fm = FileManager.default

        // Never override packaged .app bundle resources
        if let bundleRes = Bundle.main.resourceURL?.resolvingSymlinksInPath().standardizedFileURL {
            let bundlePrefix = bundleRes.path.hasSuffix("/") ? bundleRes.path : (bundleRes.path + "/")
            if webappRootURL.path.hasPrefix(bundlePrefix) {
                return nil
            }
        }

        // Sibling `drawio-bridge` directory (e.g. repo `Resources/drawio-bridge` alongside `Resources/drawio-webapp`)
        let siblingBridge = webappRootURL
            .deletingLastPathComponent()
            .appendingPathComponent("drawio-bridge", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        if fm.fileExists(atPath: siblingBridge.appendingPathComponent("PostConfig.js").path) {
            return siblingBridge
        }

        // Repo dev fallback when running from source without explicit custom root
        if !hasExplicitRoot {
            let repoBridge = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/drawio-bridge", isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            if fm.fileExists(atPath: repoBridge.appendingPathComponent("PostConfig.js").path) {
                return repoBridge
            }
        }

        return nil
    }

    public static func makeEntryURL(isDark: Bool, languageCode: String? = nil) -> URL {
        let resolvedLanguage: String = {
            let trimmed = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                return L10n.isEnglish ? "en" : "zh"
            }
            if trimmed.lowercased() == "system" {
                return L10n.isEnglish ? "en" : "zh"
            }
            return trimmed.lowercased().hasPrefix("en") ? "en" : "zh"
        }()

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = "/index.html"
        components.queryItems = [
            URLQueryItem(name: "offline", value: "1"),
            URLQueryItem(name: "stealth", value: "1"),
            URLQueryItem(name: "pwa", value: "0"),
            URLQueryItem(name: "splash", value: "0"),
            URLQueryItem(name: "drafts", value: "0"),
            URLQueryItem(name: "nowarn", value: "1"),
            URLQueryItem(name: "picker", value: "0"),
            URLQueryItem(name: "browser", value: "0"),
            URLQueryItem(name: "sync", value: "none"),
            URLQueryItem(name: "db", value: "0"),
            URLQueryItem(name: "gapi", value: "0"),
            URLQueryItem(name: "od", value: "0"),
            URLQueryItem(name: "ms365", value: "0"),
            URLQueryItem(name: "tr", value: "0"),
            URLQueryItem(name: "gh", value: "0"),
            URLQueryItem(name: "gl", value: "0"),
            URLQueryItem(name: "math-output", value: "svg"),
            URLQueryItem(name: "lang", value: resolvedLanguage),
            URLQueryItem(name: "dark", value: isDark ? "1" : "0")
        ]
        if let resolved = components.url {
            return resolved
        }
        return URL(fileURLWithPath: "/index.html")
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks.withLock { _ = $0.insert(taskID) }

        guard let requestURL = urlSchemeTask.request.url else {
            finishWithError(urlSchemeTask, taskID: taskID, code: NSURLErrorBadURL)
            return
        }

        let method = urlSchemeTask.request.httpMethod?.uppercased() ?? "GET"
        let isHeadRequest = (method == "HEAD")

        if method == "OPTIONS" {
            respond(
                urlSchemeTask,
                taskID: taskID,
                url: requestURL,
                statusCode: 204,
                mimeType: "text/plain; charset=utf-8",
                data: Data(),
                isHeadRequest: true,
                isImmutable: false,
                attachDocumentCSP: false
            )
            return
        }

        guard let rootURL = webappRootURL else {
            respond(
                urlSchemeTask,
                taskID: taskID,
                url: requestURL,
                statusCode: 500,
                mimeType: "text/html; charset=utf-8",
                data: Data("<html><body><h3>Node Flow offline engine missing</h3></body></html>".utf8),
                isHeadRequest: isHeadRequest,
                isImmutable: false,
                attachDocumentCSP: true
            )
            return
        }

        var relativePath = requestURL.path
        while relativePath.hasPrefix("/") {
            relativePath.removeFirst()
        }
        if relativePath.isEmpty {
            relativePath = "index.html"
        }

        let candidateURL = rootURL.appendingPathComponent(relativePath).standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : (rootURL.path + "/")
        guard candidateURL.path == rootURL.path || candidateURL.path.hasPrefix(rootPrefix) else {
            finishWithError(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        let ext = candidateURL.pathExtension.lowercased()
        let mimeType = Self.mimeTypes[ext] ?? "application/octet-stream"
        let isEntryHTML = (ext == "html" || ext == "htm")
        let bridgeFileName = Self.bridgeConfigFilenames[relativePath]
        let isConfigJS = (bridgeFileName != nil)
        let bridgeRoot = self.bridgeOverrideRootURL

        ioQueue.async { [weak self] in
            guard let self else { return }
            guard self.activeTasks.withLock({ $0.contains(taskID) }) else { return }

            var resolvedTarget: URL?
            if let bridgeFileName, let bridgeRoot {
                let bridgePrefix = bridgeRoot.path.hasSuffix("/") ? bridgeRoot.path : (bridgeRoot.path + "/")
                let overrideCandidate = bridgeRoot
                    .appendingPathComponent(bridgeFileName)
                    .resolvingSymlinksInPath()
                    .standardizedFileURL
                var isDir: ObjCBool = false
                if overrideCandidate.path.hasPrefix(bridgePrefix),
                   FileManager.default.fileExists(atPath: overrideCandidate.path, isDirectory: &isDir),
                   !isDir.boolValue {
                    resolvedTarget = overrideCandidate
                }
            }

            if resolvedTarget == nil {
                let fallbackTarget = candidateURL.resolvingSymlinksInPath().standardizedFileURL
                guard fallbackTarget.path == rootURL.path || fallbackTarget.path.hasPrefix(rootPrefix) else {
                    self.finishWithError(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
                    return
                }
                resolvedTarget = fallbackTarget
            }

            guard let finalTarget = resolvedTarget else {
                self.finishWithError(urlSchemeTask, taskID: taskID, code: NSURLErrorFileDoesNotExist)
                return
            }

            do {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: finalTarget.path, isDirectory: &isDir), !isDir.boolValue else {
                    self.respond(
                        urlSchemeTask,
                        taskID: taskID,
                        url: requestURL,
                        statusCode: 404,
                        mimeType: "text/plain; charset=utf-8",
                        data: Data("Not Found".utf8),
                        isHeadRequest: isHeadRequest,
                        isImmutable: false,
                        attachDocumentCSP: false
                    )
                    return
                }
                let data = try Data(contentsOf: finalTarget, options: .mappedIfSafe)
                self.respond(
                    urlSchemeTask,
                    taskID: taskID,
                    url: requestURL,
                    statusCode: 200,
                    mimeType: mimeType,
                    data: data,
                    isHeadRequest: isHeadRequest,
                    isImmutable: !isEntryHTML && !isConfigJS,
                    attachDocumentCSP: isEntryHTML
                )
            } catch {
                self.respond(
                    urlSchemeTask,
                    taskID: taskID,
                    url: requestURL,
                    statusCode: 404,
                    mimeType: "text/plain; charset=utf-8",
                    data: Data("Not Found".utf8),
                    isHeadRequest: isHeadRequest,
                    isImmutable: false,
                    attachDocumentCSP: false
                )
            }
        }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        activeTasks.withLock { _ = $0.remove(taskID) }
    }

    private func respond(
        _ task: any WKURLSchemeTask,
        taskID: ObjectIdentifier,
        url: URL,
        statusCode: Int,
        mimeType: String,
        data: Data,
        isHeadRequest: Bool,
        isImmutable: Bool,
        attachDocumentCSP: Bool
    ) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let isStillActive = self.activeTasks.withLock { $0.remove(taskID) != nil }
            guard isStillActive else { return }

            var headers: [String: String] = [
                "Content-Type": mimeType,
                "Content-Length": "\(data.count)",
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
                "Access-Control-Allow-Headers": "*",
                "Cache-Control": isImmutable ? "public, max-age=31536000, immutable" : "no-cache"
            ]
            if attachDocumentCSP {
                headers["Content-Security-Policy"] = Self.offlineCSP
            }

            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            ) else { return }

            task.didReceive(response)
            if !isHeadRequest && !data.isEmpty {
                task.didReceive(data)
            }
            task.didFinish()
        }
    }

    private func finishWithError(_ task: any WKURLSchemeTask, taskID: ObjectIdentifier, code: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.activeTasks.withLock({ $0.remove(taskID) != nil }) else { return }
            task.didFailWithError(NSError(domain: NSURLErrorDomain, code: code))
        }
    }
}
