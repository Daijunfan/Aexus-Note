import Foundation
import AppKit
import Combine
import CoreGraphics
@preconcurrency import PDFKit
import XCTest
@testable import AexusStudy

@MainActor
final class V2Lane08ThumbnailCacheTests: XCTestCase {
    func testIdenticalRequestsCoalesceAndDifferentSizesRemainIndependent() async throws {
        let document = try makeDocument()
        let documentID = UUID()
        let smallSize = CGSize(width: 200, height: 268)
        let largeSize = CGSize(width: 720, height: 980)
        let smallKey = PDFThumbnailTestSize(smallSize)
        let largeKey = PDFThumbnailTestSize(largeSize)
        let smallStarted = expectation(description: "Small variant started")
        let largeStarted = expectation(description: "Large variant started")
        let largeCompleted = expectation(description: "Large variant committed")
        let smallCompleted = expectation(description: "Small variant committed")
        let renderer = PDFThumbnailControlledRenderer { size, call in
            if size == smallKey, call == 1 { smallStarted.fulfill() }
            if size == largeKey, call == 1 { largeStarted.fulfill() }
        }
        let admission = StudyWorkAdmission(maximumConcurrent: 2, maximumPerKind: 2)
        let cache = makeCache(admission: admission, renderer: renderer)
        let observer = cache.$revision.dropFirst().sink { revision in
            if revision == 1 { largeCompleted.fulfill() }
            if revision == 2 { smallCompleted.fulfill() }
        }
        defer { observer.cancel() }

        for _ in 0..<12 {
            cache.requestThumbnailIfNeeded(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: smallSize
            )
        }
        cache.requestThumbnailIfNeeded(
            pdfDocument: document, documentId: documentID,
            pageIndex: 0, rotation: 0, targetSize: largeSize
        )
        XCTAssertEqual(cache.pendingRequestCount, 2)
        await fulfillment(of: [smallStarted, largeStarted], timeout: 5)
        let smallCalls = await renderer.callCount(size: smallSize)
        let largeCalls = await renderer.callCount(size: largeSize)
        XCTAssertEqual(smallCalls, 1)
        XCTAssertEqual(largeCalls, 1)

        // Complete in a known order to verify the legacy last-completed alias.
        let largeImage = NSImage(size: largeSize)
        await renderer.finish(size: largeSize, call: 1, image: largeImage)
        await fulfillment(of: [largeCompleted], timeout: 5)
        XCTAssertTrue(
            cache.cachedImage(documentId: documentID, pageIndex: 0, rotation: 0) === largeImage
        )
        let smallImage = NSImage(size: smallSize)
        await renderer.finish(size: smallSize, call: 1, image: smallImage)
        await fulfillment(of: [smallCompleted], timeout: 5)
        XCTAssertTrue(
            cache.cachedImage(documentId: documentID, pageIndex: 0, rotation: 0) === smallImage
        )
        XCTAssertTrue(
            cache.cachedImage(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: smallSize
            ) === smallImage
        )
        XCTAssertTrue(
            cache.cachedImage(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: largeSize
            ) === largeImage
        )
        XCTAssertEqual(cache.pendingRequestCount, 0)

        for size in [smallSize, largeSize] {
            cache.requestThumbnailIfNeeded(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: size
            )
        }
        XCTAssertEqual(cache.pendingRequestCount, 0)
        let finalSmallCalls = await renderer.callCount(size: smallSize)
        let finalLargeCalls = await renderer.callCount(size: largeSize)
        XCTAssertEqual(finalSmallCalls, 1)
        XCTAssertEqual(finalLargeCalls, 1)
        await renderer.releaseAll()
    }

    func testRetiredResultsCannotPublishOrRemoveCurrentRequest() async throws {
        for retirement in Retirement.allCases {
            let originalDocument = try makeDocument()
            let currentDocument = originalDocument
            let documentID = UUID()
            let size = CGSize(width: 200, height: 268)
            let firstStarted = expectation(description: "\(retirement): old renderer started")
            let secondStarted = expectation(description: "\(retirement): current renderer started")
            let oldRetired = expectation(description: "\(retirement): old permit released")
            let accepted = expectation(description: "\(retirement): current result accepted")
            let renderer = PDFThumbnailControlledRenderer { _, call in
                if call == 1 { firstStarted.fulfill() }
                if call == 2 { secondStarted.fulfill() }
            }
            let admission = StudyWorkAdmission(maximumConcurrent: 2, maximumPerKind: 2)
            let cache = makeCache(admission: admission, renderer: renderer)
            cache.requestThumbnailIfNeeded(
                pdfDocument: originalDocument, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: size
            )
            await fulfillment(of: [firstStarted], timeout: 5)
            let oldGeneration = cache.generation(
                pdfDocument: originalDocument, documentId: documentID
            )

            switch retirement {
            case .invalidate:
                cache.invalidate(documentId: documentID)
            case .rotationRoundTrip:
                // The request below retires this intermediate job before the next suspension.
                cache.requestThumbnailIfNeeded(
                    pdfDocument: originalDocument, documentId: documentID,
                    pageIndex: 0, rotation: 90, targetSize: size
                )
            }
            cache.requestThumbnailIfNeeded(
                pdfDocument: currentDocument, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: size
            )
            let revisionBeforeResults = cache.revision
            XCTAssertNotEqual(
                cache.generation(pdfDocument: originalDocument, documentId: documentID),
                oldGeneration
            )
            XCTAssertEqual(cache.pendingRequestCount, 1)
            let observer = cache.$revision.dropFirst().sink { revision in
                if revision == revisionBeforeResults + 1 { accepted.fulfill() }
            }
            await fulfillment(of: [secondStarted], timeout: 5)

            // Both renderers actually hold a permit. The current one stays paused.
            // A retired intermediate job may also still be queued.
            let marker = Task {
                await admission.run(kind: .pdf, priority: .userInitiated) {
                    oldRetired.fulfill()
                }
            }
            let queued = await waitForPending(atLeast: 1, admission: admission)
            XCTAssertTrue(queued)
            await renderer.finish(size: size, call: 1, image: NSImage(size: size))
            await fulfillment(of: [oldRetired], timeout: 5)
            XCTAssertEqual(cache.revision, revisionBeforeResults)
            XCTAssertEqual(cache.pendingRequestCount, 1)
            XCTAssertNil(
                cache.cachedImage(
                    pdfDocument: currentDocument, documentId: documentID,
                    pageIndex: 0, rotation: 0, targetSize: size
                )
            )

            let currentImage = NSImage(size: size)
            await renderer.finish(size: size, call: 2, image: currentImage)
            await fulfillment(of: [accepted], timeout: 5)
            XCTAssertEqual(cache.revision, revisionBeforeResults + 1)
            XCTAssertEqual(cache.pendingRequestCount, 0)
            XCTAssertTrue(
                cache.cachedImage(
                    pdfDocument: currentDocument, documentId: documentID,
                    pageIndex: 0, rotation: 0, targetSize: size
                ) === currentImage
            )
            let calls = await renderer.callCount(size: size)
            XCTAssertEqual(calls, 2)
            observer.cancel()
            await renderer.releaseAll()
            await marker.value
        }
    }

    func testInvalidatedQueuedRequestSkipsRendererBeforeCurrentRequestStarts() async throws {
        let document = try makeDocument()
        let documentID = UUID()
        let obsoleteSize = CGSize(width: 100, height: 120)
        let currentSize = CGSize(width: 200, height: 268)
        let currentKey = PDFThumbnailTestSize(currentSize)
        let blockerStarted = expectation(description: "Admission occupied")
        let currentStarted = expectation(description: "Current renderer started")
        let accepted = expectation(description: "Current queued result committed")
        let release = PDFThumbnailReleaseGate()
        let admission = StudyWorkAdmission(maximumConcurrent: 1, maximumPerKind: 1)
        let blocker = Task {
            await admission.run(kind: .content, priority: .userInitiated) {
                blockerStarted.fulfill()
                await release.wait()
            }
        }
        await fulfillment(of: [blockerStarted], timeout: 5)

        let renderer = PDFThumbnailControlledRenderer { size, call in
            if size == currentKey, call == 1 { currentStarted.fulfill() }
        }
        let cache = makeCache(admission: admission, renderer: renderer)
        cache.requestThumbnailIfNeeded(
            pdfDocument: document, documentId: documentID,
            pageIndex: 0, rotation: 0, targetSize: obsoleteSize
        )
        let oldQueued = await waitForPending(atLeast: 1, admission: admission)
        XCTAssertTrue(oldQueued)
        cache.invalidate(documentId: documentID)
        let revisionBeforeResult = cache.revision
        let observer = cache.$revision.dropFirst().sink { revision in
            if revision == revisionBeforeResult + 1 { accepted.fulfill() }
        }
        defer { observer.cancel() }
        cache.requestThumbnailIfNeeded(
            pdfDocument: document, documentId: documentID,
            pageIndex: 0, rotation: 0, targetSize: currentSize
        )
        let bothQueued = await waitForPending(atLeast: 2, admission: admission)
        XCTAssertTrue(bothQueued)
        XCTAssertEqual(cache.pendingRequestCount, 1)

        await release.open()
        await blocker.value
        await fulfillment(of: [currentStarted], timeout: 5)
        // FIFO with one permit proves the old job has already completed its preflight.
        let obsoleteCalls = await renderer.callCount(size: obsoleteSize)
        let currentCalls = await renderer.callCount(size: currentSize)
        XCTAssertEqual(obsoleteCalls, 0)
        XCTAssertEqual(currentCalls, 1)

        let image = NSImage(size: currentSize)
        await renderer.finish(size: currentSize, call: 1, image: image)
        await fulfillment(of: [accepted], timeout: 5)
        XCTAssertTrue(
            cache.cachedImage(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: currentSize
            ) === image
        )
        XCTAssertNil(
            cache.cachedImage(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: 0, targetSize: obsoleteSize
            )
        )
        XCTAssertEqual(cache.pendingRequestCount, 0)
        await renderer.releaseAll()
    }

    func testRequestIdentityIncludesEverySourceAndOutputDimension() throws {
        let document = try makeDocument()
        let replacement = try makeDocument()
        let documentID = UUID()
        let generation = UUID()
        let size = CGSize(width: 200, height: 268)

        func request(
            document: PDFDocument?, id: UUID, page: Int = 0, rotation: Int = 0,
            size: CGSize, generation: UUID?
        ) -> StudyPDFThumbnailRequestID {
            StudyPDFThumbnailRequestID(
                document: document, documentId: id, pageIndex: page,
                rotation: rotation, targetSize: size, generation: generation
            )
        }
        let baseline = request(document: document, id: documentID, size: size, generation: generation)
        XCTAssertEqual(
            baseline, request(document: document, id: documentID, size: size, generation: generation)
        )
        let changed = [
            request(document: replacement, id: documentID, size: size, generation: generation),
            request(document: nil, id: documentID, size: size, generation: generation),
            request(document: document, id: UUID(), size: size, generation: generation),
            request(document: document, id: documentID, page: 1, size: size, generation: generation),
            request(document: document, id: documentID, rotation: 90, size: size, generation: generation),
            request(document: document, id: documentID, size: CGSize(width: 201, height: 268), generation: generation),
            request(document: document, id: documentID, size: CGSize(width: 200, height: 269), generation: generation),
            request(document: document, id: documentID, size: size, generation: UUID()),
            request(document: document, id: documentID, size: size, generation: nil)
        ]
        for value in changed { XCTAssertNotEqual(baseline, value) }
    }

    func testLiveInstancesStayIndependentAcrossRotationAndDocumentInvalidation() async throws {
        let documentA = try makeDocument()
        let documentB = try makeDocument()
        let documentID = UUID()
        let size = CGSize(width: 200, height: 268)
        let starts = [
            "Initial A0 renderer started",
            "Initial B0 renderer started",
            "A90 renderer started",
            "B90 renderer started",
            "A0 renderer started after rotation retirement",
            "A0 renderer started after document invalidation",
            "B0 renderer started after document invalidation"
        ].map { expectation(description: $0) }
        let initialBCommitted = expectation(description: "Initial B committed first")
        let initialACommitted = expectation(description: "Initial A committed later")
        let freshBCommitted = expectation(description: "Fresh B committed first")
        let freshACommitted = expectation(description: "Fresh A committed later")

        let renderer = PDFThumbnailControlledRenderer { _, call in
            if call >= 1, call <= starts.count {
                starts[call - 1].fulfill()
            }
        }
        let admission = StudyWorkAdmission(maximumConcurrent: 2, maximumPerKind: 2)
        let cache = makeCache(admission: admission, renderer: renderer)

        let request: @MainActor (PDFDocument, Int) -> Void = { document, rotation in
            cache.requestThumbnailIfNeeded(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: rotation, targetSize: size
            )
        }
        let image: @MainActor (PDFDocument, Int) -> NSImage? = { document, rotation in
            cache.cachedImage(
                pdfDocument: document, documentId: documentID,
                pageIndex: 0, rotation: rotation, targetSize: size
            )
        }
        let generation: @MainActor (PDFDocument) -> UUID? = { document in
            cache.generation(pdfDocument: document, documentId: documentID)
        }
        let legacyImage: @MainActor () -> NSImage? = {
            cache.cachedImage(documentId: documentID, pageIndex: 0, rotation: 0)
        }
        let observer = cache.$revision.dropFirst().sink { revision in
            switch revision {
            case 1: initialBCommitted.fulfill()
            case 2: initialACommitted.fulfill()
            case 4: freshBCommitted.fulfill()
            case 5: freshACommitted.fulfill()
            default: break
            }
        }
        defer { observer.cancel() }

        // Establish two live instances with the same logical ID and output dimensions.
        request(documentA, 0)
        await fulfillment(of: [starts[0]], timeout: 5)
        let initialGenerationA = generation(documentA)
        XCTAssertNotNil(initialGenerationA)

        request(documentB, 0)
        await fulfillment(of: [starts[1]], timeout: 5)
        let initialGenerationB = generation(documentB)
        XCTAssertNotNil(initialGenerationB)
        XCTAssertEqual(generation(documentA), initialGenerationA)
        XCTAssertEqual(cache.pendingRequestCount, 2)

        let initialImageB = NSImage(size: size)
        await renderer.finish(size: size, call: 2, image: initialImageB)
        await fulfillment(of: [initialBCommitted], timeout: 5)
        XCTAssertTrue(image(documentB, 0) === initialImageB)
        XCTAssertTrue(legacyImage() === initialImageB)

        let initialImageA = NSImage(size: size)
        await renderer.finish(size: size, call: 1, image: initialImageA)
        await fulfillment(of: [initialACommitted], timeout: 5)
        XCTAssertTrue(image(documentA, 0) === initialImageA)
        XCTAssertTrue(image(documentB, 0) === initialImageB)
        XCTAssertTrue(legacyImage() === initialImageB)
        XCTAssertEqual(cache.pendingRequestCount, 0)

        // Warm requests select the compatibility source without changing either epoch.
        for _ in 0..<8 {
            request(documentA, 0)
            XCTAssertTrue(legacyImage() === initialImageA)
            XCTAssertEqual(generation(documentA), initialGenerationA)
            XCTAssertEqual(generation(documentB), initialGenerationB)

            request(documentB, 0)
            XCTAssertTrue(legacyImage() === initialImageB)
            XCTAssertEqual(generation(documentA), initialGenerationA)
            XCTAssertEqual(generation(documentB), initialGenerationB)
        }
        XCTAssertEqual(cache.revision, 2)
        XCTAssertEqual(cache.pendingRequestCount, 0)
        let warmCalls = await renderer.callCount(size: size)
        XCTAssertEqual(warmCalls, 2)

        // Rotating A must not retire B's warm source or change B's generation.
        request(documentA, 90)
        await fulfillment(of: [starts[2]], timeout: 5)
        let rotatedGenerationA = generation(documentA)
        XCTAssertNotEqual(rotatedGenerationA, initialGenerationA)
        XCTAssertEqual(generation(documentB), initialGenerationB)
        XCTAssertNil(image(documentA, 0))
        XCTAssertTrue(image(documentB, 0) === initialImageB)

        request(documentB, 90)
        await fulfillment(of: [starts[3]], timeout: 5)
        let rotatedGenerationB = generation(documentB)
        XCTAssertNotEqual(rotatedGenerationB, initialGenerationB)
        XCTAssertEqual(generation(documentA), rotatedGenerationA)
        XCTAssertEqual(cache.pendingRequestCount, 2)

        // A90 and B90 occupy both permits. Returning A to zero must queue a fresh epoch.
        request(documentA, 0)
        let returnedGenerationA = generation(documentA)
        XCTAssertNotEqual(returnedGenerationA, rotatedGenerationA)
        XCTAssertNotEqual(returnedGenerationA, initialGenerationA)
        XCTAssertEqual(generation(documentB), rotatedGenerationB)
        let returnedAQueued = await waitForPending(atLeast: 1, admission: admission)
        XCTAssertTrue(returnedAQueued)

        // A0 can begin only after the retired A90 completion has returned its permit.
        // No document invalidation has occurred, so this independently tests rotation retirement.
        await renderer.finish(size: size, call: 3, image: NSImage(size: size))
        await fulfillment(of: [starts[4]], timeout: 5)
        XCTAssertEqual(cache.revision, 2)
        XCTAssertEqual(cache.pendingRequestCount, 2)
        XCTAssertEqual(generation(documentA), returnedGenerationA)
        XCTAssertEqual(generation(documentB), rotatedGenerationB)
        XCTAssertNil(image(documentA, 0))
        XCTAssertNil(image(documentA, 90))
        XCTAssertNil(image(documentB, 90))

        // A0 call 5 and B90 call 4 remain paused, with one active worker per instance.
        cache.invalidate(documentId: documentID)
        XCTAssertEqual(cache.revision, 3)
        XCTAssertEqual(cache.pendingRequestCount, 0)
        XCTAssertNotEqual(generation(documentA), returnedGenerationA)
        XCTAssertNotEqual(generation(documentB), rotatedGenerationB)
        XCTAssertNil(image(documentA, 0))
        XCTAssertNil(image(documentB, 90))
        XCTAssertNil(legacyImage())

        // Confirm FIFO admission order before allowing either obsolete worker to complete.
        request(documentA, 0)
        let freshGenerationA = generation(documentA)
        let freshAQueued = await waitForPending(atLeast: 1, admission: admission)
        XCTAssertTrue(freshAQueued)

        request(documentB, 0)
        let freshGenerationB = generation(documentB)
        let bothFreshQueued = await waitForPending(atLeast: 2, admission: admission)
        XCTAssertTrue(bothFreshQueued)
        XCTAssertEqual(generation(documentA), freshGenerationA)
        XCTAssertEqual(cache.pendingRequestCount, 2)

        // Releasing old B admits fresh A; its start proves B's obsolete completion finished.
        await renderer.finish(size: size, call: 4, image: NSImage(size: size))
        await fulfillment(of: [starts[5]], timeout: 5)
        XCTAssertEqual(cache.revision, 3)
        XCTAssertEqual(cache.pendingRequestCount, 2)

        // Fresh A remains paused. Releasing old A now admits fresh B.
        await renderer.finish(size: size, call: 5, image: NSImage(size: size))
        await fulfillment(of: [starts[6]], timeout: 5)
        XCTAssertEqual(cache.revision, 3)
        XCTAssertEqual(cache.pendingRequestCount, 2)
        XCTAssertNil(image(documentA, 0))
        XCTAssertNil(image(documentB, 0))
        XCTAssertNil(image(documentA, 90))
        XCTAssertNil(image(documentB, 90))
        XCTAssertNil(legacyImage())

        let freshImageB = NSImage(size: size)
        await renderer.finish(size: size, call: 7, image: freshImageB)
        await fulfillment(of: [freshBCommitted], timeout: 5)
        XCTAssertTrue(image(documentB, 0) === freshImageB)
        XCTAssertTrue(legacyImage() === freshImageB)

        let freshImageA = NSImage(size: size)
        await renderer.finish(size: size, call: 6, image: freshImageA)
        await fulfillment(of: [freshACommitted], timeout: 5)
        XCTAssertTrue(image(documentA, 0) === freshImageA)
        XCTAssertTrue(image(documentB, 0) === freshImageB)
        XCTAssertTrue(legacyImage() === freshImageB)
        XCTAssertNil(image(documentA, 90))
        XCTAssertNil(image(documentB, 90))
        XCTAssertEqual(generation(documentA), freshGenerationA)
        XCTAssertEqual(generation(documentB), freshGenerationB)
        XCTAssertEqual(cache.pendingRequestCount, 0)
        XCTAssertEqual(cache.revision, 5)

        // Also invalidate two completed warm entries, not only in-flight requests.
        cache.invalidate(documentId: documentID)
        XCTAssertNotEqual(generation(documentA), freshGenerationA)
        XCTAssertNotEqual(generation(documentB), freshGenerationB)
        XCTAssertNil(image(documentA, 0))
        XCTAssertNil(image(documentB, 0))
        XCTAssertNil(legacyImage())
        XCTAssertEqual(cache.pendingRequestCount, 0)
        XCTAssertEqual(cache.revision, 6)

        let calls = await renderer.callCount(size: size)
        XCTAssertEqual(calls, 7)
        await renderer.releaseAll()
    }

    private enum Retirement: CaseIterable {
        case invalidate
        case rotationRoundTrip
    }

    private func makeCache(
        admission: StudyWorkAdmission,
        renderer: PDFThumbnailControlledRenderer
    ) -> StudyPDFThumbnailCache {
        StudyPDFThumbnailCache(admission: admission) { _, size in
            await renderer.render(size: size)
        }
    }

    private func makeDocument() throws -> PDFDocument {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var box = CGRect(x: 0, y: 0, width: 200, height: 268)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    private func waitForPending(atLeast count: Int, admission: StudyWorkAdmission) async -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            let state = await admission.snapshot()
            if state.pending >= count { return true }
            await Task.yield()
        } while Date() < deadline
        return false
    }
}

private struct PDFThumbnailTestSize: Hashable, Sendable {
    let width: Double
    let height: Double

    init(_ size: CGSize) {
        width = Double(size.width)
        height = Double(size.height)
    }

    var cgSize: CGSize {
        CGSize(width: CGFloat(width), height: CGFloat(height))
    }
}

private actor PDFThumbnailControlledRenderer {
    private struct Key: Hashable {
        let size: PDFThumbnailTestSize
        let call: Int
    }

    private var calls: [PDFThumbnailTestSize: Int] = [:]
    private var pending: [Key: CheckedContinuation<NSImage, Never>] = [:]
    private var isReleased = false
    private let onStart: @Sendable (PDFThumbnailTestSize, Int) -> Void

    init(onStart: @escaping @Sendable (PDFThumbnailTestSize, Int) -> Void) {
        self.onStart = onStart
    }

    func render(size: CGSize) async -> NSImage {
        guard !isReleased else { return NSImage(size: size) }
        let sizeKey = PDFThumbnailTestSize(size)
        calls[sizeKey, default: 0] += 1
        let call = calls[sizeKey, default: 0]
        return await withCheckedContinuation { continuation in
            pending[Key(size: sizeKey, call: call)] = continuation
            onStart(sizeKey, call)
        }
    }

    func callCount(size: CGSize) -> Int {
        calls[PDFThumbnailTestSize(size), default: 0]
    }

    func finish(size: CGSize, call: Int, image: NSImage) {
        let key = Key(size: PDFThumbnailTestSize(size), call: call)
        pending.removeValue(forKey: key)?.resume(returning: image)
    }

    func releaseAll() {
        isReleased = true
        let continuations = pending
        pending.removeAll()
        for (key, continuation) in continuations {
            continuation.resume(returning: NSImage(size: key.size.cgSize))
        }
    }
}

private actor PDFThumbnailReleaseGate {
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
