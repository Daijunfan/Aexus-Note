import XCTest
import Foundation
import Dispatch
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import AexusCore

private func v2Lane03CacheIsReadable<Key: Hashable & Sendable, Value>(
    _ cache: AexusLRUCache<Key, Value>
) -> Bool {
    let finished = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .userInitiated).async {
        _ = cache.stats()
        finished.signal()
    }
    return finished.wait(timeout: .now() + 2) == .success
}

private final class V2Lane03ReleaseProbe {
    private let onRelease: () -> Void

    init(_ onRelease: @escaping () -> Void) {
        self.onRelease = onRelease
    }

    deinit { onRelease() }
}

final class V2Lane03CacheTests: XCTestCase {
    func testMaximumCostBudgetEvictsBeforeAdditionAndTrimHandlesBoundary() {
        let cache = AexusLRUCache<String, Int>(maxCount: 2, maxCostBytes: Int.max)
        cache.insert(1, forKey: "full", costBytes: Int.max)
        cache.trim(toFraction: 1)
        XCTAssertEqual(cache.stats().totalCostBytes, Int.max)

        cache.insert(2, forKey: "small", costBytes: 1)
        XCTAssertNil(cache.value(forKey: "full"))
        XCTAssertEqual(cache.value(forKey: "small"), 2)
        XCTAssertEqual(cache.stats().totalCostBytes, 1)

        cache.insert(3, forKey: "full", costBytes: Int.max)
        cache.trim(toFraction: Double(1).nextDown)
        XCTAssertEqual(cache.stats().count, 0)
        XCTAssertEqual(cache.stats().totalCostBytes, 0)
    }

    func testOversizedValuesDoNotEvictUnrelatedEntries() {
        let cache = AexusLRUCache<String, String>(maxCount: 3, maxCostBytes: 1024)
        cache.insert("old", forKey: "key", costBytes: 128)
        cache.insert("survivor", forKey: "other", costBytes: 128)
        cache.insert("oversized", forKey: "new", costBytes: Int.max)
        XCTAssertEqual(cache.value(forKey: "key"), "old")
        XCTAssertEqual(cache.value(forKey: "other"), "survivor")

        cache.insert("replacement", forKey: "key", costBytes: Int.max)
        XCTAssertNil(cache.value(forKey: "key"))
        XCTAssertEqual(cache.value(forKey: "other"), "survivor")
        XCTAssertEqual(cache.stats().totalCostBytes, 128)

        let produced = cache.getOrInsert(forKey: "computed", costEstimator: { _ in Int.max }) {
            "usable result"
        }
        XCTAssertEqual(produced, "usable result")
        XCTAssertNil(cache.value(forKey: "computed"))
        XCTAssertEqual(cache.stats().count, 1)
    }

    func testRecencyAndReplacementKeepCostAccountingConsistent() {
        let cache = AexusLRUCache<String, Int>(maxCount: 3, maxCostBytes: 1024)
        cache.insert(1, forKey: "a", costBytes: 400)
        cache.insert(2, forKey: "b", costBytes: 300)
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        cache.insert(3, forKey: "c", costBytes: 500)
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.stats().totalCostBytes, 900)

        cache.insert(4, forKey: "a", costBytes: 100)
        cache.insert(5, forKey: "d", costBytes: 500)
        XCTAssertNil(cache.value(forKey: "c"))
        XCTAssertEqual(cache.value(forKey: "a"), 4)
        XCTAssertEqual(cache.value(forKey: "d"), 5)
        XCTAssertEqual(cache.stats().count, 2)
        XCTAssertEqual(cache.stats().totalCostBytes, 600)
    }

    func testPredicateCanReenterAndReplacementSurvivesSnapshotRemoval() {
        let cache = AexusLRUCache<String, Int>(maxCount: 2, maxCostBytes: 1024)
        cache.insert(1, forKey: "key", costBytes: 128)
        cache.removeValues { key in
            guard v2Lane03CacheIsReadable(cache) else {
                XCTFail("Predicate ran while the cache lock was held")
                return false
            }
            cache.insert(2, forKey: key, costBytes: 256)
            return true
        }
        XCTAssertEqual(cache.value(forKey: "key"), 2)
        XCTAssertEqual(cache.stats().count, 1)
        XCTAssertEqual(cache.stats().totalCostBytes, 256)
    }

    func testReplacementAndEvictionReleaseValuesOutsideLock() {
        let cache = AexusLRUCache<String, V2Lane03ReleaseProbe>(maxCount: 1, maxCostBytes: 1024)
        var releases = 0
        var allReleasesWereUnlocked = true
        func probe() -> V2Lane03ReleaseProbe {
            V2Lane03ReleaseProbe {
                releases += 1
                allReleasesWereUnlocked = v2Lane03CacheIsReadable(cache) && allReleasesWereUnlocked
            }
        }
        cache.insert(probe(), forKey: "same")
        cache.insert(probe(), forKey: "same")
        cache.insert(probe(), forKey: "different")
        cache.removeAll()
        XCTAssertEqual(releases, 3)
        XCTAssertTrue(allReleasesWereUnlocked)
    }

    func testDeferredRetirementKeepsOldValuesAliveUntilCallerUnlocks() {
        let cache = AexusLRUCache<String, V2Lane03ReleaseProbe>(maxCount: 1)
        var releases = 0
        cache.insert(V2Lane03ReleaseProbe { releases += 1 }, forKey: "old")
        var retirement: AexusCacheRetirement? = cache.insertDeferringRetirement(
            V2Lane03ReleaseProbe {}, forKey: "new", costBytes: 1
        )
        XCTAssertEqual(releases, 0)
        XCTAssertNil(cache.value(forKey: "old"))
        withExtendedLifetime(retirement) {}
        retirement = nil
        XCTAssertEqual(releases, 1)
    }

    func testHitRateDoesNotOverflowUInt64Counters() {
        func rate(_ hits: UInt64, _ misses: UInt64) -> Double {
            AexusCacheStats(
                count: 0, totalCostBytes: 0, maxCount: 1, maxCostBytes: 1024,
                hits: hits, misses: misses, evictions: 0
            ).hitRate
        }
        XCTAssertEqual(rate(.max, .max), 0.5, accuracy: 1e-15)
        XCTAssertEqual(rate(.max, 1), 1, accuracy: 1e-15)
        XCTAssertEqual(rate(0, 0), 0)
    }

    func testEqualPixelLimitsPreserveDifferentLogicalImageScales() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scale.png")
        try Self.writePNG(to: url)
        let cache = AexusRenderCache()
        let at2x = try XCTUnwrap(cache.thumbnail(for: url, maxPixelSize: 40, scale: 2))
        let at1x = try XCTUnwrap(cache.thumbnail(for: url, maxPixelSize: 80, scale: 1))
        XCTAssertEqual(at2x.size.width, 40, accuracy: 0.001)
        XCTAssertEqual(at2x.size.height, 20, accuracy: 0.001)
        XCTAssertEqual(at1x.size.width, 80, accuracy: 0.001)
        XCTAssertEqual(at1x.size.height, 40, accuracy: 0.001)
        XCTAssertEqual(cache.peekThumbnail(for: url, maxPixelSize: 40, scale: 2)?.size, at2x.size)
        XCTAssertEqual(cache.peekThumbnail(for: url, maxPixelSize: 80, scale: 1)?.size, at1x.size)
    }

    func testExpiredPeekSurvivesUntilAsyncValidationObservesDeletion() async throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("expiry.png")
        try Self.writePNG(to: url)
        let cache = AexusRenderCache()
        _ = try XCTUnwrap(cache.thumbnail(for: url))
        try FileManager.default.removeItem(at: url)
        // This checks expiration behavior, not a performance threshold.
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertNil(cache.cachedThumbnail(for: url))
        XCTAssertNotNil(cache.peekThumbnail(for: url))

        let refreshed = await cache.thumbnailAsync(for: url)
        XCTAssertNil(refreshed)
        XCTAssertNil(cache.peekThumbnail(for: url))
    }

    func testPDFProbeChurnDoesNotHideAnUnrelatedWarmImage() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("warm.png")
        try Self.writePNG(to: url)
        let cache = AexusRenderCache()
        _ = try XCTUnwrap(cache.thumbnail(for: url))
        for index in 0..<520 {
            _ = cache.pdfThumbnail(for: directory.appendingPathComponent("missing-\(index).pdf"))
        }
        XCTAssertNotNil(cache.peekThumbnail(for: url))
    }

    func testInvalidationRemovesOnlyMatchingFileAndAllowsReload() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first.png")
        let second = directory.appendingPathComponent("second.png")
        try Self.writePNG(to: first)
        try Self.writePNG(to: second)
        let cache = AexusRenderCache()
        _ = try XCTUnwrap(cache.thumbnail(for: first))
        _ = try XCTUnwrap(cache.thumbnail(for: second))

        cache.invalidate(url: first)
        XCTAssertNil(cache.peekThumbnail(for: first))
        XCTAssertNotNil(cache.peekThumbnail(for: second))
        XCTAssertNotNil(cache.thumbnail(for: first))
        cache.invalidatePrefix(directoryURL: directory)
        XCTAssertNil(cache.peekThumbnail(for: first))
        XCTAssertNil(cache.peekThumbnail(for: second))
    }

    func testInvalidationNotificationIsScopedAndDeliveredOnMainQueue() async throws {
        let cache = AexusRenderCache()
        let url = URL(fileURLWithPath: "/tmp/V2Lane03-notification.png")
        let observed = expectation(description: "Scoped invalidation")
        let token = NotificationCenter.default.addObserver(
            forName: AexusRenderCache.didInvalidateNotification, object: cache, queue: nil
        ) { notification in
            XCTAssertTrue(Thread.isMainThread)
            guard let scope = notification.userInfo?[AexusRenderCache.invalidationUserInfoKey]
                as? AexusRenderCache.Invalidation else {
                XCTFail("Missing invalidation scope")
                observed.fulfill()
                return
            }
            XCTAssertTrue(scope.affects(url))
            XCTAssertFalse(scope.affects(URL(fileURLWithPath: "/tmp/V2Lane03-other.png")))
            observed.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        cache.invalidate(url: url)
        await fulfillment(of: [observed], timeout: 2)
        withExtendedLifetime(cache) {}
    }

    func testDirectoryInvalidationRespectsPathBoundaries() {
        let scope = AexusRenderCache.Invalidation.directory("/tmp/V2Lane03")
        XCTAssertTrue(scope.affects(URL(fileURLWithPath: "/tmp/V2Lane03")))
        XCTAssertTrue(scope.affects(URL(fileURLWithPath: "/tmp/V2Lane03/child.png")))
        XCTAssertFalse(scope.affects(URL(fileURLWithPath: "/tmp/V2Lane03-other/child.png")))
    }

    func testPrecancelledThumbnailAsyncRejectsColdAndWarmRequests() async throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cancel.png")
        try Self.writePNG(to: url)
        for preload in [false, true] {
            let cache = AexusRenderCache()
            if preload { _ = try XCTUnwrap(cache.thumbnail(for: url)) }
            let task = Task.detached { [cache, url] () -> Bool in
                withUnsafeCurrentTask { $0?.cancel() }
                return await cache.thumbnailAsync(for: url) == nil
            }
            let returnedNil = await task.value
            XCTAssertTrue(returnedNil)
            XCTAssertEqual(cache.peekThumbnail(for: url) != nil, preload)
        }
    }

    func testSVGCacheDistinguishesOriginalUTF8BytesAndTheme() {
        let cache = AexusRenderCache()
        let composed = "<text>\u{00E9}</text>"
        let decomposed = "<text>e\u{0301}</text>"
        XCTAssertEqual(cache.cachedPreviewSVG(forXML: composed, isDark: false) { "first" }, "first")
        XCTAssertEqual(cache.cachedPreviewSVG(forXML: decomposed, isDark: false) { "second" }, "second")
        XCTAssertEqual(cache.cachedPreviewSVG(forXML: composed, isDark: true) { "dark" }, "dark")
        XCTAssertEqual(cache.cachedPreviewSVG(forXML: composed, isDark: false) { "unexpected" }, "first")
    }

    func testFormulaCachePreservesExactFontSize() throws {
        let cache = AexusRenderCache()
        let first = NSImage(size: NSSize(width: 2, height: 2))
        let second = NSImage(size: NSSize(width: 3, height: 3))
        _ = cache.formulaImage(expression: "x", displayMode: false, fontSize: 14.01, isDark: false) { first }
        let result = try XCTUnwrap(cache.formulaImage(
            expression: "x", displayMode: false, fontSize: 14.04, isDark: false
        ) { second })
        XCTAssertEqual(result.size, second.size)
    }

    private static func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "V2Lane03Cache-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func writePNG(to url: URL) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 160, height: 80, bitsPerComponent: 8, bytesPerRow: 160 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
