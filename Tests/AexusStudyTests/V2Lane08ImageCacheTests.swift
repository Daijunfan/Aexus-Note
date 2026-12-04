import Foundation
import AppKit
import Combine
import XCTest
@testable import AexusStudy

@MainActor
final class V2Lane08ImageCacheTests: XCTestCase {
    func testCompletionOnlyPublishesMatchingPathAndCoalescesRequests() async {
        let started = expectation(description: "One path load started")
        let loaded = expectation(description: "Matching source received image")
        let loader = ControlledLoader { path, call in
            if path == "a", call == 1 { started.fulfill() }
        }
        let cache = makeCache(loader: loader)
        let sourceA = cache.source(forPath: "a")
        let sourceB = cache.source(forPath: "b")
        XCTAssertTrue(sourceA === cache.source(forPath: "a"))
        var publicationsA = 0
        var publicationsB = 0
        let observerA = sourceA.$image.dropFirst().sink { image in
            publicationsA += 1
            if image != nil { loaded.fulfill() }
        }
        let observerB = sourceB.$image.dropFirst().sink { _ in publicationsB += 1 }
        defer {
            observerA.cancel()
            observerB.cancel()
        }

        for _ in 0..<12 { cache.preloadIfNeeded(atPath: "a") }
        XCTAssertEqual(cache.pendingRequestCount, 1)
        await fulfillment(of: [started], timeout: 5)
        let image = NSImage(size: CGSize(width: 16, height: 16))
        await loader.finish(path: "a", call: 1, image: image)
        await fulfillment(of: [loaded], timeout: 5)

        XCTAssertTrue(sourceA.image === image)
        XCTAssertNil(sourceB.image)
        XCTAssertEqual(publicationsA, 1)
        XCTAssertEqual(publicationsB, 0)
        XCTAssertEqual(cache.revision, 1)
        let count = await loader.callCount(path: "a")
        XCTAssertEqual(count, 1)
        await loader.releaseAll()
    }

    func testRunningInvalidationsRejectOldResultAndCoalesceOneReplacement() async {
        let firstStarted = expectation(description: "Old load started")
        let secondStarted = expectation(description: "Replacement load started")
        let accepted = expectation(description: "Fresh image accepted")
        let loader = ControlledLoader { _, call in
            if call == 1 { firstStarted.fulfill() }
            if call == 2 { secondStarted.fulfill() }
        }
        let cache = makeCache(loader: loader)
        let source = cache.source(forPath: "a")
        var deliveredImages = 0
        let observer = source.$image.dropFirst().sink { image in
            if image != nil {
                deliveredImages += 1
                accepted.fulfill()
            }
        }
        defer { observer.cancel() }

        cache.preloadIfNeeded(atPath: "a")
        await fulfillment(of: [firstStarted], timeout: 5)
        for _ in 0..<32 { cache.invalidate(path: "a") }
        XCTAssertEqual(cache.pendingRequestCount, 1)
        let oldImage = NSImage(size: CGSize(width: 16, height: 16))
        await loader.finish(path: "a", call: 1, image: oldImage)
        await fulfillment(of: [secondStarted], timeout: 5)
        XCTAssertNil(source.image)
        XCTAssertEqual(cache.revision, 0)
        XCTAssertEqual(deliveredImages, 0)

        let freshImage = NSImage(size: CGSize(width: 20, height: 20))
        await loader.finish(path: "a", call: 2, image: freshImage)
        await fulfillment(of: [accepted], timeout: 5)
        XCTAssertTrue(source.image === freshImage)
        XCTAssertEqual(deliveredImages, 1)
        XCTAssertEqual(cache.revision, 1)
        let count = await loader.callCount(path: "a")
        XCTAssertEqual(count, 2)
        await loader.releaseAll()
    }

    func testQueuedInvalidationsUseLatestGenerationWithoutAnotherDecode() async {
        let admission = StudyWorkAdmission(maximumConcurrent: 1, maximumPerKind: 1)
        let blockerStarted = expectation(description: "Admission occupied")
        let started = expectation(description: "Latest queued load started")
        let accepted = expectation(description: "Queued image accepted")
        let release = ReleaseGate()
        let blocker = Task {
            await admission.run(kind: .content, priority: .userInitiated) {
                blockerStarted.fulfill()
                await release.wait()
            }
        }
        await fulfillment(of: [blockerStarted], timeout: 5)
        let loader = ControlledLoader { _, call in
            if call == 1 { started.fulfill() }
        }
        let cache = makeCache(loader: loader, admission: admission)
        let source = cache.source(forPath: "queued")
        let observer = source.$image.dropFirst().sink { image in
            if image != nil { accepted.fulfill() }
        }
        defer { observer.cancel() }
        cache.preloadIfNeeded(atPath: "queued")
        let isQueued = await waitForPending(1, admission: admission)
        XCTAssertTrue(isQueued)
        for _ in 0..<64 { cache.invalidate(path: "queued") }
        XCTAssertEqual(cache.pendingRequestCount, 1)
        let beforeRelease = await loader.callCount(path: "queued")
        XCTAssertEqual(beforeRelease, 0)

        await release.open()
        await blocker.value
        await fulfillment(of: [started], timeout: 5)
        let image = NSImage(size: CGSize(width: 16, height: 16))
        await loader.finish(path: "queued", call: 1, image: image)
        await fulfillment(of: [accepted], timeout: 5)
        XCTAssertTrue(source.image === image)
        XCTAssertEqual(cache.revision, 1)
        let count = await loader.callCount(path: "queued")
        XCTAssertEqual(count, 1)
        await loader.releaseAll()
    }

    func testOversizedOriginalReachesLiveSourceWithoutWarmRetentionOrReloadLoop() async {
        let started = expectation(description: "Original image load started")
        let accepted = expectation(description: "Original image delivered")
        let loader = ControlledLoader { _, call in
            if call == 1 { started.fulfill() }
        }
        let cache = makeCache(loader: loader, maxCostBytes: 1_024)
        var source: StudySnapshotImageSource? = cache.source(forPath: "large")
        weak var weakSource = source
        let observer = source!.$image.dropFirst().sink { image in
            if image != nil { accepted.fulfill() }
        }
        cache.preloadIfNeeded(atPath: "large")
        await fulfillment(of: [started], timeout: 5)
        let original = NSImage(size: CGSize(width: 32, height: 32))
        await loader.finish(path: "large", call: 1, image: original)
        await fulfillment(of: [accepted], timeout: 5)

        XCTAssertTrue(source?.image === original)
        XCTAssertEqual(source?.image?.size, CGSize(width: 32, height: 32))
        XCTAssertTrue(cache.cachedImage(atPath: "large") === original)
        XCTAssertEqual(cache.retentionStats().count, 0)
        XCTAssertEqual(cache.retentionStats().totalCostBytes, 0)
        for _ in 0..<12 { cache.preloadIfNeeded(atPath: "large") }
        XCTAssertEqual(cache.pendingRequestCount, 0)
        let count = await loader.callCount(path: "large")
        XCTAssertEqual(count, 1)

        observer.cancel()
        source = nil
        XCTAssertNil(weakSource)
        for index in 0..<65 { _ = cache.source(forPath: "transient-\(index)") }
        XCTAssertLessThanOrEqual(cache.registeredSourceCount, 32)
        await loader.releaseAll()
    }

    func testWarmRetentionHonorsEstimatedByteBudget() async {
        let completed = expectation(description: "All warm images completed")
        completed.expectedFulfillmentCount = 3
        let cache = StudySnapshotImageCache(
            maxCount: 96,
            maxCostBytes: 2_048,
            admission: StudyWorkAdmission()
        ) { _ in
            NSImage(size: CGSize(width: 16, height: 16))
        }
        let observer = cache.$revision.dropFirst().sink { _ in completed.fulfill() }
        defer { observer.cancel() }
        for path in ["a", "b", "c"] { cache.preloadIfNeeded(atPath: path) }
        await fulfillment(of: [completed], timeout: 5)

        let stats = cache.retentionStats()
        XCTAssertEqual(stats.count, 2)
        XCTAssertEqual(stats.totalCostBytes, 2_048)
        XCTAssertLessThanOrEqual(stats.totalCostBytes, stats.maxCostBytes)
        let retainedCount = ["a", "b", "c"].filter { cache.cachedImage(atPath: $0) != nil }.count
        XCTAssertEqual(retainedCount, 2)
    }

    func testWarmRetentionHonorsCountLimit() async {
        let completed = expectation(description: "All count-limited images completed")
        completed.expectedFulfillmentCount = 3
        let cache = StudySnapshotImageCache(
            maxCount: 2,
            maxCostBytes: 16_384,
            admission: StudyWorkAdmission()
        ) { _ in
            NSImage(size: CGSize(width: 16, height: 16))
        }
        let observer = cache.$revision.dropFirst().sink { _ in completed.fulfill() }
        defer { observer.cancel() }
        for path in ["a", "b", "c"] { cache.preloadIfNeeded(atPath: path) }
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertEqual(cache.retentionStats().count, 2)
        XCTAssertEqual(cache.retentionStats().totalCostBytes, 2_048)
    }

    func testRetiredJobCannotRemoveNewRequestAfterSynchronousLoad() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 1,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 4,
            bitsPerPixel: 32
        ))
        let pixels = try XCTUnwrap(bitmap.bitmapData)
        pixels.initialize(repeating: 255, count: 4)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("study-snapshot-\(UUID().uuidString).png")
        try data.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let path = fileURL.path
        let firstStarted = expectation(description: "Old job started")
        let secondStarted = expectation(description: "New job started")
        let oldRetired = expectation(description: "Old job released its permit")
        let accepted = expectation(description: "New job result accepted")
        let admission = StudyWorkAdmission(maximumConcurrent: 2, maximumPerKind: 2)
        let loader = ControlledLoader { _, call in
            if call == 1 { firstStarted.fulfill() }
            if call == 2 { secondStarted.fulfill() }
        }
        let cache = makeCache(loader: loader, admission: admission)
        let source = cache.source(forPath: path)
        cache.preloadIfNeeded(atPath: path)
        await fulfillment(of: [firstStarted], timeout: 5)

        let synchronousImage = cache.image(atPath: path)
        XCTAssertNotNil(synchronousImage)
        XCTAssertTrue(source.image === synchronousImage)
        XCTAssertEqual(cache.revision, 0)
        cache.invalidate(path: path)
        XCTAssertNil(source.image)
        XCTAssertEqual(cache.pendingRequestCount, 1)
        let observer = source.$image.dropFirst().sink { image in
            if image != nil { accepted.fulfill() }
        }
        defer { observer.cancel() }
        await fulfillment(of: [secondStarted], timeout: 5)

        // Both permits are occupied. The marker starts only after the old job finishes.
        let marker = Task {
            await admission.run(kind: .snapshot, priority: .utility) {
                oldRetired.fulfill()
            }
        }
        let markerIsQueued = await waitForPending(1, admission: admission)
        XCTAssertTrue(markerIsQueued)
        await loader.finish(
            path: path,
            call: 1,
            image: NSImage(size: CGSize(width: 16, height: 16))
        )
        await fulfillment(of: [oldRetired], timeout: 5)
        XCTAssertNil(source.image)
        XCTAssertEqual(cache.revision, 0)
        XCTAssertEqual(cache.pendingRequestCount, 1)

        let freshImage = NSImage(size: CGSize(width: 20, height: 20))
        await loader.finish(path: path, call: 2, image: freshImage)
        await fulfillment(of: [accepted], timeout: 5)
        XCTAssertTrue(source.image === freshImage)
        XCTAssertEqual(cache.revision, 1)
        XCTAssertEqual(cache.pendingRequestCount, 0)
        let count = await loader.callCount(path: path)
        XCTAssertEqual(count, 2)
        await loader.releaseAll()
        await marker.value
    }

    func testCostUsesExistingBitmapStrideAndCountsDuplicateRepresentationOnce() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 3,
            pixelsHigh: 5,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 32,
            bitsPerPixel: 32
        ))
        let image = NSImage(size: CGSize(width: 3, height: 5))
        image.addRepresentation(bitmap)
        image.addRepresentation(bitmap)
        XCTAssertEqual(StudyImageMemoryCost.estimate(image: image), 160)
        XCTAssertEqual(bitmap.pixelsWide, 3)
        XCTAssertEqual(bitmap.pixelsHigh, 5)
        XCTAssertEqual(image.size, CGSize(width: 3, height: 5))
    }

    private func makeCache(
        loader: ControlledLoader,
        admission: StudyWorkAdmission = StudyWorkAdmission(),
        maxCostBytes: Int = 128 * 1024 * 1024
    ) -> StudySnapshotImageCache {
        StudySnapshotImageCache(maxCostBytes: maxCostBytes, admission: admission, backgroundLoader: { path in
            await loader.load(path: path)
        })
    }

    private func waitForPending(_ count: Int, admission: StudyWorkAdmission) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if await admission.snapshot().pending == count { return true }
            await Task.yield()
        } while Date() < deadline
        return false
    }

    private actor ControlledLoader {
        private struct Key: Hashable {
            let path: String
            let call: Int
        }

        private var calls: [String: Int] = [:]
        private var pending: [Key: CheckedContinuation<NSImage?, Never>] = [:]
        private var isReleased = false
        private let onStart: @Sendable (String, Int) -> Void

        init(onStart: @escaping @Sendable (String, Int) -> Void) {
            self.onStart = onStart
        }

        func load(path: String) async -> NSImage? {
            guard !isReleased else { return nil }
            calls[path, default: 0] += 1
            let call = calls[path, default: 0]
            return await withCheckedContinuation { continuation in
                pending[Key(path: path, call: call)] = continuation
                onStart(path, call)
            }
        }

        func callCount(path: String) -> Int { calls[path, default: 0] }

        func finish(path: String, call: Int, image: NSImage?) {
            pending.removeValue(forKey: Key(path: path, call: call))?.resume(returning: image)
        }

        func releaseAll() {
            isReleased = true
            let continuations = Array(pending.values)
            pending.removeAll()
            for continuation in continuations { continuation.resume(returning: nil) }
        }
    }

    private actor ReleaseGate {
        private var isOpen = false
        private var pending: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { pending.append($0) }
        }

        func open() {
            isOpen = true
            let continuations = pending
            pending.removeAll()
            for continuation in continuations { continuation.resume() }
        }
    }
}
