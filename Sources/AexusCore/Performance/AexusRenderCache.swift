import AppKit
import Darwin
import Foundation
import ImageIO
import PDFKit
import os


// MARK: - Shared Render Caches (Thumbnails, PDF Previews, Draw.io SVG, Math/LaTeX)

/// Centralized, memory-pressure-aware render cache preventing main-thread bitmap re-decoding
/// and scroll-time image flicker across Notes Gallery, Attachment Cards, Draw.io Studio, and Math/LaTeX blocks.
public final class AexusRenderCache: @unchecked Sendable {
    public static let shared = AexusRenderCache()
    public static let didInvalidateNotification = Notification.Name("com.aexus.notes.renderCacheDidInvalidate")
    public static let invalidationUserInfoKey = "invalidation"

    /// Path-scoped content changes, delivered on the main queue after cache locks are released.
    public enum Invalidation: Sendable {
        case file(String)
        case directory(String)
        case all

        public func affects(_ url: URL) -> Bool {
            let path = url.standardizedFileURL.path
            switch self {
            case .file(let changedPath):
                return path == changedPath
            case .directory(let directory):
                let prefix = directory.hasSuffix("/") ? directory : directory + "/"
                return path == directory || path.hasPrefix(prefix)
            case .all:
                return true
            }
        }
    }

    public struct FileStamp: Hashable, Sendable {
        public let path: String
        public let mtimeSec: Int
        public let mtimeNsec: Int
        public let fileSize: Int64

        public init(url: URL) {
            self.init(standardizedPath: url.standardizedFileURL.path)
        }

        fileprivate init(standardizedPath: String) {
            self.path = standardizedPath
            var st = Darwin.stat()
            if standardizedPath.withCString({ stat($0, &st) }) == 0 {
                self.mtimeSec = st.st_mtimespec.tv_sec
                self.mtimeNsec = st.st_mtimespec.tv_nsec
                self.fileSize = st.st_size
            } else {
                self.mtimeSec = 0
                self.mtimeNsec = 0
                self.fileSize = -1
            }
        }
    }

    private struct ThumbnailKey: Hashable, Sendable {
        let path: String
        let pixelLimit: Int
        let scale: CGFloat
    }

    private struct PDFThumbnailKey: Hashable, Sendable {
        let path: String
        let pageIndex: Int
        let pixelLimit: Int
    }

    private struct SVGSourceKey: Hashable, Sendable {
        let xml: Data
        let isDark: Bool
    }

    private struct SVGImageKey: Hashable, Sendable {
        let svg: Data
        let isDark: Bool
        let widthPx: Int
        let heightPx: Int
    }

    private struct FormulaKey: Hashable, Sendable {
        let expression: Data
        let displayMode: Bool
        let fontSize: CGFloat
        let isDark: Bool
    }

    private struct CachedFileImage {
        let stamp: FileStamp
        let expiresAtNs: UInt64
        let image: NSImage?
    }

    private enum FileRequest: Hashable {
        case thumbnail(ThumbnailKey)
        case pdf(PDFThumbnailKey)

        var path: String {
            switch self {
            case .thumbnail(let key): return key.path
            case .pdf(let key): return key.path
            }
        }
    }

    /// Exists only while a request has active file probes; all fields use fileLoadLockPtr.
    private final class FileLoadState {
        var generation: UInt64 = 0
        var nextProbe: UInt64 = 0
        var latestCommittedProbe: UInt64 = 0
        var activeCount = 0
    }

    private struct FileLoad {
        let request: FileRequest
        let state: FileLoadState
        let generation: UInt64
        let probe: UInt64
    }

    private let thumbnailCache: AexusLRUCache<ThumbnailKey, CachedFileImage>
    private let pdfThumbnailCache: AexusLRUCache<PDFThumbnailKey, CachedFileImage>
    private let svgStringCache: AexusLRUCache<SVGSourceKey, String>
    private let svgImageCache: AexusLRUCache<SVGImageKey, NSImage>
    private let formulaImageCache: AexusLRUCache<FormulaKey, NSImage>
    private let memoryPressureSource: DispatchSourceMemoryPressure?
    private let fileLoadLockPtr: UnsafeMutablePointer<os_unfair_lock>
    private var fileLoads: [FileRequest: FileLoadState] = [:]
    private static let stampCacheTTLNs: UInt64 = 250_000_000

    public init(
        maxThumbnailBytes: Int = 96 * 1024 * 1024,
        maxPDFPreviewBytes: Int = 64 * 1024 * 1024,
        maxSVGBytes: Int = 64 * 1024 * 1024,
        maxFormulaBytes: Int = 32 * 1024 * 1024
    ) {
        self.thumbnailCache = AexusLRUCache(maxCount: 512, maxCostBytes: maxThumbnailBytes)
        self.pdfThumbnailCache = AexusLRUCache(maxCount: 256, maxCostBytes: maxPDFPreviewBytes)
        self.svgStringCache = AexusLRUCache(maxCount: 256, maxCostBytes: 16 * 1024 * 1024)
        self.svgImageCache = AexusLRUCache(maxCount: 192, maxCostBytes: maxSVGBytes)
        self.formulaImageCache = AexusLRUCache(maxCount: 512, maxCostBytes: maxFormulaBytes)
        let stampLock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        stampLock.initialize(to: os_unfair_lock())
        self.fileLoadLockPtr = stampLock

        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        self.memoryPressureSource = source
        source.setEventHandler { [weak self] in
            guard let self, let event = self.memoryPressureSource?.data else { return }
            if event.contains(.critical) {
                self.clearAllCachedValues()
            } else if event.contains(.warning) {
                self.purgeMemoryPressure()
            }
        }
        source.resume()
    }

    deinit {
        memoryPressureSource?.cancel()
        fileLoadLockPtr.deinitialize(count: 1)
        fileLoadLockPtr.deallocate()
    }

    private func beginFileLoad(_ request: FileRequest) -> FileLoad {
        os_unfair_lock_lock(fileLoadLockPtr)
        defer { os_unfair_lock_unlock(fileLoadLockPtr) }
        let state: FileLoadState
        if let existing = fileLoads[request] {
            state = existing
        } else {
            state = FileLoadState()
            fileLoads[request] = state
        }
        state.nextProbe &+= 1
        state.activeCount += 1
        return FileLoad(
            request: request, state: state,
            generation: state.generation, probe: state.nextProbe
        )
    }

    /// Publishes newer completed probes and keeps rejected work from reviving retired content.
    private func finishFileLoad(_ load: FileLoad, stamp: FileStamp, image: NSImage?) -> NSImage? {
        let entry = CachedFileImage(
            stamp: stamp,
            expiresAtNs: DispatchTime.now().uptimeNanoseconds &+ Self.stampCacheTTLNs,
            image: image
        )
        let cost = Self.cacheCost(
            stamp.path.utf8.count, stamp.path.utf8.count, 64,
            image.map(Self.estimateImageCostBytes) ?? 0
        )
        var retirement: AexusCacheRetirement?
        var result: NSImage?
        os_unfair_lock_lock(fileLoadLockPtr)
        let state = load.state
        if state.generation == load.generation {
            if load.probe >= state.latestCommittedProbe {
                state.latestCommittedProbe = load.probe
                switch load.request {
                case .thumbnail(let key):
                    retirement = thumbnailCache.insertDeferringRetirement(entry, forKey: key, costBytes: cost)
                case .pdf(let key):
                    retirement = pdfThumbnailCache.insertDeferringRetirement(entry, forKey: key, costBytes: cost)
                }
                result = image
            } else {
                // The winning probe may have observed a replacement, deletion or decode failure.
                switch load.request {
                case .thumbnail(let key): result = thumbnailCache.value(forKey: key)?.image
                case .pdf(let key): result = pdfThumbnailCache.value(forKey: key)?.image
                }
            }
        }
        state.activeCount -= 1
        if state.activeCount == 0 {
            fileLoads.removeValue(forKey: load.request)
        }
        os_unfair_lock_unlock(fileLoadLockPtr)
        withExtendedLifetime(retirement) {}
        return result
    }

    private static func thumbnailKey(for url: URL, maxPixelSize: CGFloat, scale: CGFloat) -> ThumbnailKey {
        let resolvedScale = max(1.0, scale)
        return ThumbnailKey(
            path: url.standardizedFileURL.path,
            pixelLimit: max(32, Int((maxPixelSize * resolvedScale).rounded())),
            scale: resolvedScale
        )
    }

    private static func pdfThumbnailKey(
        for url: URL, pageIndex: Int, maxDimension: CGFloat, scale: CGFloat
    ) -> PDFThumbnailKey {
        PDFThumbnailKey(
            path: url.standardizedFileURL.path,
            pageIndex: max(0, pageIndex),
            pixelLimit: max(48, Int((maxDimension * max(1.0, scale)).rounded()))
        )
    }

    // MARK: - 1. ImageIO Hardware-Downsampled Image Thumbnails

    /// Memory-only lookup requiring an unexpired file stamp. A miss is refreshed by thumbnailAsync.
    public func cachedThumbnail(
        for url: URL,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let key = Self.thumbnailKey(for: url, maxPixelSize: maxPixelSize, scale: scale)
        guard let entry = thumbnailCache.value(forKey: key),
              DispatchTime.now().uptimeNanoseconds < entry.expiresAtNs else { return nil }
        return entry.image
    }

    /// Keeps a decoded preview visible while an asynchronous load revalidates its file stamp.
    /// The stamp and image share one cache entry; peeking performs no file I/O or TTL extension.
    public func peekThumbnail(
        for url: URL,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let key = Self.thumbnailKey(for: url, maxPixelSize: maxPixelSize, scale: scale)
        return thumbnailCache.value(forKey: key)?.image
    }

    /// Synchronously loads a downsampled image. UI callers use thumbnailAsync for file work.
    public func thumbnail(
        for url: URL,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let key = Self.thumbnailKey(for: url, maxPixelSize: maxPixelSize, scale: scale)
        let load = beginFileLoad(.thumbnail(key))
        let stamp = FileStamp(standardizedPath: key.path)
        guard stamp.fileSize > 0 else {
            return finishFileLoad(load, stamp: stamp, image: nil)
        }
        if let entry = thumbnailCache.value(forKey: key),
           entry.stamp == stamp, let image = entry.image {
            return finishFileLoad(load, stamp: stamp, image: image)
        }
        let decoded = AexusPerfMetrics.shared.measure(.thumbnailDecode) {
            Self.decodeDownsampledImage(at: url, pixelLimit: key.pixelLimit, scale: key.scale)
        }
        return finishFileLoad(load, stamp: stamp, image: decoded)
    }

    /// Asynchronously fetches or decodes a downsampled thumbnail off the main thread when cold.
    public func thumbnailAsync(
        for url: URL,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if let warm = cachedThumbnail(for: url, maxPixelSize: maxPixelSize, scale: scale) {
            return warm
        }
        let worker = Task.detached(priority: .userInitiated) { [self] () -> NSImage? in
            guard !Task.isCancelled else { return nil }
            let image = self.thumbnail(for: url, maxPixelSize: maxPixelSize, scale: scale)
            return Task.isCancelled ? nil : image
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        return Task.isCancelled ? nil : result
    }

    /// Unified convenience router for `Attachment` thumbnails (handles `.image`, `.sketch`, and `.pdf`).
    public func thumbnail(
        for attachment: Attachment,
        store: AttachmentStore,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let url = store.fileURL(for: attachment)
        switch attachment.kind {
        case .image, .sketch:
            return thumbnail(for: url, maxPixelSize: maxPixelSize, scale: scale)
        case .pdf:
            return pdfThumbnail(for: url, pageIndex: 0, maxDimension: maxPixelSize, scale: scale)
        case .audio, .file:
            return nil
        }
    }

    // MARK: - 2. PDF Page Previews

    public func cachedPDFThumbnail(
        for url: URL,
        pageIndex: Int = 0,
        maxDimension: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let key = Self.pdfThumbnailKey(
            for: url, pageIndex: pageIndex, maxDimension: maxDimension, scale: scale
        )
        guard let entry = pdfThumbnailCache.value(forKey: key),
              DispatchTime.now().uptimeNanoseconds < entry.expiresAtNs else { return nil }
        return entry.image
    }

    public func pdfThumbnail(
        for url: URL,
        pageIndex: Int = 0,
        maxDimension: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let key = Self.pdfThumbnailKey(
            for: url, pageIndex: pageIndex, maxDimension: maxDimension, scale: scale
        )
        let load = beginFileLoad(.pdf(key))
        let stamp = FileStamp(standardizedPath: key.path)
        guard stamp.fileSize > 0 else {
            return finishFileLoad(load, stamp: stamp, image: nil)
        }
        if let entry = pdfThumbnailCache.value(forKey: key),
           entry.stamp == stamp, let image = entry.image {
            return finishFileLoad(load, stamp: stamp, image: image)
        }
        let rendered: NSImage? = AexusPerfMetrics.shared.measure(.pdfPreview) {
            guard let doc = PDFDocument(url: url),
                  key.pageIndex < doc.pageCount,
                  let page = doc.page(at: key.pageIndex) else { return nil }
            let targetSize = CGSize(width: CGFloat(key.pixelLimit), height: CGFloat(key.pixelLimit))
            return page.thumbnail(of: targetSize, for: .cropBox)
        }
        return finishFileLoad(load, stamp: stamp, image: rendered)
    }

    // MARK: - 3. Draw.io XML -> SVG String & Raster Preview Cache

    /// Caches compiled Draw.io previews by exact XML bytes and theme polarity.
    public func cachedPreviewSVG(
        forXML xmlContent: String,
        isDark: Bool,
        generator: () -> String
    ) -> String {
        let key = SVGSourceKey(xml: Data(xmlContent.utf8), isDark: isDark)
        if let hit = svgStringCache.value(forKey: key) {
            return hit
        }
        return AexusPerfMetrics.shared.measure(.svgPreview) {
            let generated = generator()
            svgStringCache.insert(
                generated, forKey: key, costBytes: Self.cacheCost(key.xml.count, generated.utf8.count)
            )
            return generated
        }
    }

    /// Rasterizes and caches an `NSImage` preview from a Draw.io SVG string.
    public func svgPreviewImage(
        svgString: String,
        isDark: Bool,
        targetSize: CGSize = CGSize(width: 480, height: 300)
    ) -> NSImage? {
        guard !svgString.isEmpty else { return nil }
        let widthPx = max(32, Int(targetSize.width.rounded()))
        let heightPx = max(32, Int(targetSize.height.rounded()))
        let key = SVGImageKey(
            svg: Data(svgString.utf8), isDark: isDark, widthPx: widthPx, heightPx: heightPx
        )
        if let hit = svgImageCache.value(forKey: key) {
            return hit
        }
        return AexusPerfMetrics.shared.measure(.svgPreview) {
            guard let data = svgString.data(using: .utf8),
                  let image = NSImage(data: data) else {
                return nil
            }
            image.size = NSSize(width: widthPx, height: heightPx)
            svgImageCache.insert(
                image, forKey: key, costBytes: Self.cacheCost(key.svg.count, Self.estimateImageCostBytes(image))
            )
            return image
        }
    }

    /// Convenience pipeline compiling Draw.io `<mxfile>` XML into a cached vector `<svg>` and rasterized `NSImage`.
    public func svgPreviewImage(
        fromXML xmlContent: String,
        isDark: Bool,
        targetSize: CGSize = CGSize(width: 480, height: 300)
    ) -> NSImage? {
        guard let svg = DrawioCompilerEngine.generatePreviewSVG(fromXML: xmlContent, isDark: isDark) else {
            return nil
        }
        return svgPreviewImage(svgString: svg, isDark: isDark, targetSize: targetSize)
    }

    // MARK: - 4. Math / LaTeX Formula Render Cache

    public func cachedFormulaImage(
        expression: String,
        displayMode: Bool,
        fontSize: CGFloat,
        isDark: Bool
    ) -> NSImage? {
        let key = FormulaKey(
            expression: Data(expression.utf8), displayMode: displayMode, fontSize: fontSize, isDark: isDark
        )
        return formulaImageCache.value(forKey: key)
    }

    public func formulaImage(
        expression: String,
        displayMode: Bool,
        fontSize: CGFloat,
        isDark: Bool,
        renderer: () -> NSImage?
    ) -> NSImage? {
        let key = FormulaKey(
            expression: Data(expression.utf8), displayMode: displayMode, fontSize: fontSize, isDark: isDark
        )
        if let hit = formulaImageCache.value(forKey: key) {
            return hit
        }
        return AexusPerfMetrics.shared.measure(.formulaRender) {
            guard let rendered = renderer() else { return nil }
            formulaImageCache.insert(
                rendered, forKey: key,
                costBytes: Self.cacheCost(key.expression.count, Self.estimateImageCostBytes(rendered))
            )
            return rendered
        }
    }

    // MARK: - Invalidation & Memory Hygiene

    /// Invalidates any cached image or PDF previews matching the file URL.
    public func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        invalidateFileImages { $0 == path }
        publishInvalidation(.file(path))
    }

    /// Invalidates cached previews and in-flight file probes underneath a directory.
    public func invalidatePrefix(directoryURL: URL) {
        let path = directoryURL.standardizedFileURL.path
        let prefix = path.hasSuffix("/") ? path : path + "/"
        invalidateFileImages { $0 == path || $0.hasPrefix(prefix) }
        publishInvalidation(.directory(path))
    }

    private func invalidateFileImages(where matchesPath: (String) -> Bool) {
        var retirements: [AexusCacheRetirement] = []
        os_unfair_lock_lock(fileLoadLockPtr)
        for (request, state) in fileLoads where matchesPath(request.path) {
            state.generation &+= 1
        }
        retirements.append(thumbnailCache.removeValuesDeferringRetirement { matchesPath($0.path) })
        retirements.append(pdfThumbnailCache.removeValuesDeferringRetirement { matchesPath($0.path) })
        os_unfair_lock_unlock(fileLoadLockPtr)
        withExtendedLifetime(retirements) {}
    }

    /// Evicts 50% of least-recently-used entries across all pools under system memory pressure.
    public func purgeMemoryPressure() {
        thumbnailCache.trim(toFraction: 0.5)
        pdfThumbnailCache.trim(toFraction: 0.5)
        svgStringCache.trim(toFraction: 0.5)
        svgImageCache.trim(toFraction: 0.5)
        formulaImageCache.trim(toFraction: 0.5)
    }

    /// Clears all render caches and requests scoped consumers to reload their content.
    public func removeAll() {
        clearAllCachedValues()
        publishInvalidation(.all)
    }

    private func clearAllCachedValues() {
        invalidateFileImages { _ in true }
        svgStringCache.removeAll()
        svgImageCache.removeAll()
        formulaImageCache.removeAll()
    }

    private func publishInvalidation(_ invalidation: Invalidation) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NotificationCenter.default.post(
                name: Self.didInvalidateNotification, object: self,
                userInfo: [Self.invalidationUserInfoKey: invalidation]
            )
        }
    }

    /// Diagnostic statistics per cache pool.
    public func allStats() -> [String: AexusCacheStats] {
        [
            "thumbnails": thumbnailCache.stats(),
            "pdfPreviews": pdfThumbnailCache.stats(),
            "svgStrings": svgStringCache.stats(),
            "svgImages": svgImageCache.stats(),
            "formulas": formulaImageCache.stats()
        ]
    }

    // MARK: - Private Decoders & Cost Estimators

    private static func decodeDownsampledImage(at url: URL, pixelLimit: Int, scale: CGFloat) -> NSImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelLimit
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        let logicalSize = NSSize(
            width: max(1.0, CGFloat(cgImage.width) / scale),
            height: max(1.0, CGFloat(cgImage.height) / scale)
        )
        return NSImage(cgImage: cgImage, size: logicalSize)
    }

    private static func cacheCost(_ components: Int...) -> Int {
        var total = 0
        for component in components {
            let (sum, overflow) = total.addingReportingOverflow(max(0, component))
            if overflow { return Int.max }
            total = sum
        }
        return max(1, total)
    }

    private static func estimateImageCostBytes(_ image: NSImage) -> Int {
        let width: Int
        let height: Int
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            width = rep.pixelsWide
            height = rep.pixelsHigh
        } else {
            let scaledWidth = image.size.width * 2.0
            let scaledHeight = image.size.height * 2.0
            guard scaledWidth.isFinite, scaledHeight.isFinite,
                  scaledWidth < CGFloat(Int.max), scaledHeight < CGFloat(Int.max) else { return Int.max }
            width = scaledWidth > 0 ? max(1, Int(scaledWidth)) : 1
            height = scaledHeight > 0 ? max(1, Int(scaledHeight)) : 1
        }
        let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
        return pixelOverflow || byteOverflow ? Int.max : max(256, bytes)
    }
}
