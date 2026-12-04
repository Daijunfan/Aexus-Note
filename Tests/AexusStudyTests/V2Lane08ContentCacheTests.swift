import Foundation
import XCTest
@testable import AexusStudy

final class V2Lane08ContentCacheTests: XCTestCase {
    func testConcurrentLoadsReuseParseAndWarmEntry() async throws {
        let firstStarted = expectation(description: "First parse started")
        let clientsStarted = expectation(description: "All clients started")
        clientsStarted.expectedFulfillmentCount = 12
        let parser = ControlledParser { index in
            if index == 1 { firstStarted.fulfill() }
        }
        let cache = makeCache(parser)
        let request = Request()
        let tasks = (0..<12).map { _ in
            Task {
                clientsStarted.fulfill()
                return try await request.load(cache)
            }
        }

        await fulfillment(of: [clientsStarted, firstStarted], timeout: 5)
        await parser.releaseAll()
        for task in tasks {
            let content = try await task.value
            XCTAssertEqual(try richPayload(content).title, "Fixture")
        }
        _ = try await request.load(cache)
        let count = await parser.callCount
        XCTAssertEqual(count, 1)
    }

    func testInvalidatedOlderSuccessCannotReplaceNewerContent() async throws {
        let firstStarted = expectation(description: "Old parse started")
        let secondStarted = expectation(description: "Replacement parse started")
        let parser = ControlledParser { index in
            if index == 1 { firstStarted.fulfill() }
            if index == 2 { secondStarted.fulfill() }
        }
        let cache = makeCache(parser)
        let request = Request()
        let oldTask = Task { try await request.load(cache) }
        await fulfillment(of: [firstStarted], timeout: 5)
        await cache.invalidate(documentId: request.documentId)
        let newTask = Task { try await request.load(cache) }
        await fulfillment(of: [secondStarted], timeout: 5)

        guard await parser.callCount >= 2 else {
            await parser.releaseAll()
            _ = try? await oldTask.value
            _ = try? await newTask.value
            return
        }
        await parser.succeed(2, title: "Replacement")
        let newContent = try await newTask.value
        await parser.succeed(1, title: "Old")
        let oldContent = try await oldTask.value
        await parser.releaseAll()

        XCTAssertEqual(try richPayload(newContent).title, "Replacement")
        XCTAssertEqual(try richPayload(oldContent).title, "Old")
        let cached = try await request.load(cache)
        XCTAssertEqual(try richPayload(cached).title, "Replacement")
        let count = await parser.callCount
        XCTAssertEqual(count, 2)
    }

    func testOldFailureCannotDiscardReplacementFlight() async throws {
        let firstStarted = expectation(description: "Old parse started")
        let secondStarted = expectation(description: "Replacement parse started")
        let parser = ControlledParser { index in
            if index == 1 { firstStarted.fulfill() }
            if index == 2 { secondStarted.fulfill() }
        }
        let cache = makeCache(parser)
        let request = Request()
        let oldTask = Task { try await request.load(cache) }
        await fulfillment(of: [firstStarted], timeout: 5)
        await cache.invalidate(documentId: request.documentId)
        let newTask = Task { try await request.load(cache) }
        await fulfillment(of: [secondStarted], timeout: 5)

        guard await parser.callCount >= 2 else {
            await parser.releaseAll()
            _ = try? await oldTask.value
            _ = try? await newTask.value
            return
        }
        await parser.fail(1)
        do {
            _ = try await oldTask.value
            XCTFail("The old parser should report its failure")
        } catch {
            XCTAssertTrue(error is FixtureError)
        }
        let joinedTask = Task { try await request.load(cache) }
        await parser.succeed(2, title: "Replacement")
        await parser.releaseAll()
        let newContent = try await newTask.value
        let joinedContent = try await joinedTask.value
        XCTAssertEqual(try richPayload(newContent).title, "Replacement")
        XCTAssertEqual(try richPayload(joinedContent).title, "Replacement")
        let count = await parser.callCount
        XCTAssertEqual(count, 2)
    }

    func testFailureAllowsRetryAndSuccessfulCaching() async throws {
        let parser = ControlledParser(suspended: false, failFirst: true)
        let cache = makeCache(parser)
        let request = Request()
        do {
            _ = try await request.load(cache)
            XCTFail("The first parser call should fail")
        } catch {
            XCTAssertTrue(error is FixtureError)
        }
        let content = try await request.load(cache)
        XCTAssertEqual(try richPayload(content).title, "Fixture")
        _ = try await request.load(cache)
        let count = await parser.callCount
        XCTAssertEqual(count, 2)
    }

    func testTitleAndSourceArePartOfParserIdentity() async throws {
        let parser = ControlledParser(suspended: false)
        let cache = makeCache(parser)
        let request = Request()
        let first = try await request.load(cache, title: "First", source: "https://example.com/one")
        _ = try await request.load(cache, title: "First", source: "https://example.com/one")
        let renamed = try await request.load(cache, title: "Second", source: "https://example.com/one")
        let relocated = try await request.load(cache, title: "Second", source: "https://example.com/two")
        XCTAssertEqual(try richPayload(first).title, "First")
        XCTAssertEqual(try richPayload(renamed).title, "Second")
        XCTAssertEqual(try richPayload(relocated).sourceURL, "https://example.com/two")
        let count = await parser.callCount
        XCTAssertEqual(count, 3)
    }

    func testSizeChangeInvalidatesEvenWithSameModificationDate() async throws {
        let parser = ControlledParser(suspended: false)
        let cache = makeCache(parser)
        let request = Request()
        let fileManager = FileManager.default
        let modificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        defer { try? fileManager.removeItem(at: request.fileURL) }

        try Data("A".utf8).write(to: request.fileURL)
        try fileManager.setAttributes([.modificationDate: modificationDate], ofItemAtPath: request.fileURL.path)
        _ = try await request.load(cache)
        try Data("Different size".utf8).write(to: request.fileURL)
        try fileManager.setAttributes([.modificationDate: modificationDate], ofItemAtPath: request.fileURL.path)
        _ = try await request.load(cache)
        let count = await parser.callCount
        XCTAssertEqual(count, 2)
    }

    private func makeCache(_ parser: ControlledParser) -> StudyDocumentContentCache {
        StudyDocumentContentCache(admission: StudyWorkAdmission()) { fileURL, format, title, source in
            try await parser.parse(fileURL: fileURL, format: format, title: title, source: source)
        }
    }

    private func richPayload(
        _ content: StudyLoadedDocumentContent,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> StudyRichDocumentPayload {
        guard case let .rich(payload) = content else {
            XCTFail("Expected a rich document payload", file: file, line: line)
            throw FixtureError.expectedRichContent
        }
        return payload
    }

    private struct Request: Sendable {
        let documentId = UUID()
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane08-" + UUID().uuidString + ".txt")

        func load(
            _ cache: StudyDocumentContentCache,
            title: String = "Fixture",
            source: String? = nil
        ) async throws -> StudyLoadedDocumentContent {
            try await cache.load(
                documentId: documentId,
                fileURL: fileURL,
                formatKind: .plainText,
                fallbackTitle: title,
                sourceURL: source
            )
        }
    }

    private enum FixtureError: Error {
        case parserFailure
        case expectedRichContent
    }

    private actor ControlledParser {
        private struct Pending {
            let content: StudyLoadedDocumentContent
            let continuation: CheckedContinuation<StudyLoadedDocumentContent, Error>
        }

        private var suspended: Bool
        private let failFirst: Bool
        private let onStart: @Sendable (Int) -> Void
        private var pending: [Int: Pending] = [:]
        private(set) var callCount = 0

        init(
            suspended: Bool = true,
            failFirst: Bool = false,
            onStart: @escaping @Sendable (Int) -> Void = { _ in }
        ) {
            self.suspended = suspended
            self.failFirst = failFirst
            self.onStart = onStart
        }

        func parse(
            fileURL: URL,
            format: StudyReaderContentKind,
            title: String,
            source: String?
        ) async throws -> StudyLoadedDocumentContent {
            callCount += 1
            let index = callCount
            let content = StudyLoadedDocumentContent.rich(
                payload: StudyRichDocumentPayload(title: title, sourceURL: source, chapters: [])
            )
            if failFirst && index == 1 {
                onStart(index)
                throw FixtureError.parserFailure
            }
            guard suspended else {
                onStart(index)
                return content
            }
            return try await withCheckedThrowingContinuation { continuation in
                pending[index] = Pending(content: content, continuation: continuation)
                onStart(index)
            }
        }

        func succeed(_ index: Int, title: String) {
            pending.removeValue(forKey: index)?.continuation.resume(
                returning: .rich(payload: StudyRichDocumentPayload(title: title, chapters: []))
            )
        }

        func fail(_ index: Int) {
            pending.removeValue(forKey: index)?.continuation.resume(throwing: FixtureError.parserFailure)
        }

        func releaseAll() {
            suspended = false
            let remaining = Array(pending.values)
            pending.removeAll()
            for item in remaining {
                item.continuation.resume(returning: item.content)
            }
        }
    }
}
