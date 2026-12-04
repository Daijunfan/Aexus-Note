import XCTest
import Foundation
@testable import AexusCore

final class V2Lane03MemoizationTests: XCTestCase {
    func testMemoRetainsSuccessfulEmptyResults() {
        let memo = AexusTextMemo<[String]>(maxCount: 2, maxCostBytes: 1024)
        var calls = 0
        for _ in 0..<2 {
            let result = memo.value(for: "no references", costEstimator: { _ in 0 }) {
                calls += 1
                return []
            }
            XCTAssertTrue(result.isEmpty)
        }
        XCTAssertEqual(calls, 1)
    }

    func testInputAndPayloadBudgetsBypassRetentionWithoutEvictingWarmEntry() {
        let memo = AexusTextMemo<String>(maxCount: 2, maxCostBytes: 1024, maxInputBytes: 4)
        _ = memo.value(for: "warm", costEstimator: { $0.utf8.count }) { "retained" }
        var oversizedInputCalls = 0
        var oversizedPayloadCalls = 0
        for _ in 0..<2 {
            _ = memo.value(for: "too long", costEstimator: { $0.utf8.count }) {
                oversizedInputCalls += 1
                return "input"
            }
            _ = memo.value(for: "huge", costEstimator: { _ in Int.max }) {
                oversizedPayloadCalls += 1
                return "payload"
            }
        }
        XCTAssertEqual(oversizedInputCalls, 2)
        XCTAssertEqual(oversizedPayloadCalls, 2)
        XCTAssertEqual(memo.value(for: "warm", costEstimator: { $0.utf8.count }) { "unexpected" }, "retained")
    }

    func testThrownComputationsAreNotCached() throws {
        enum ProbeFailure: Error { case expected }
        let memo = AexusTextMemo<Int>(maxCount: 2, maxCostBytes: 1024)
        XCTAssertThrowsError(try memo.value(for: "expression", costEstimator: { _ in 8 }) {
            throw ProbeFailure.expected
        })
        let recovered = memo.value(for: "expression", costEstimator: { _ in 8 }) { 42 }
        XCTAssertEqual(recovered, 42)
    }

    func testReferencesRetainOriginalUTF8AndReturnedArrayIsolation() throws {
        let composed = "[[Caf\u{00E9}]]"
        let decomposed = "[[Cafe\u{0301}]]"
        _ = LinkAndTagParser.extractNoteReferences(from: composed)
        var references = LinkAndTagParser.extractNoteReferences(from: decomposed)
        let reference = try XCTUnwrap(references.first)
        XCTAssertEqual(Data(reference.targetTitle.utf8), Data("Cafe\u{0301}".utf8))
        XCTAssertEqual(Data(reference.contextSnippet.utf8), Data(decomposed.utf8))

        references[0].targetTitle = "changed by caller"
        let repeated = try XCTUnwrap(LinkAndTagParser.extractNoteReferences(from: decomposed).first)
        XCTAssertEqual(Data(repeated.targetTitle.utf8), Data("Cafe\u{0301}".utf8))
    }

    func testTagMemoPreservesByteSensitiveRegexBoundaries() {
        // Canonically equivalent Strings can have distinct ASCII-regex match boundaries.
        XCTAssertEqual(LinkAndTagParser.extractTags(from: "#notes\u{00E9}"), ["notes"])
        XCTAssertEqual(LinkAndTagParser.extractTags(from: "#notese\u{0301}"), ["notese"])
    }

    func testReferenceMemoDoesNotCacheResolutionTargets() {
        let source = UUID()
        let firstTarget = UUID()
        let secondTarget = UUID()
        let document = NoteDocument.fromPlainText("Reference\n[[Target]]")
        let first = LinkAndTagParser.extractLinks(
            sourceNoteId: source, document: document,
            noteTargets: [(id: firstTarget, title: "Target")]
        )
        let second = LinkAndTagParser.extractLinks(
            sourceNoteId: source, document: document,
            noteTargets: [(id: secondTarget, title: "Target")]
        )
        XCTAssertEqual(first.map(\.targetNoteId), [firstTarget])
        XCTAssertEqual(second.map(\.targetNoteId), [secondTarget])
    }

    func testMathTokensReuseCurrentVariableEnvironment() {
        let engine = MathNotesEngine()
        XCTAssertNil(engine.evaluate("counter + 1 ="))
        XCTAssertEqual(engine.evaluate("counter + 1 =", variables: ["counter": 2])?.numericValue, 3)
        XCTAssertEqual(engine.evaluate("counter + 1 =", variables: ["counter": 9])?.numericValue, 10)
    }

    func testMathTokenMemoPreservesAssignmentsAndHiddenUnitSideEffects() {
        let engine = MathNotesEngine()
        let recurrence = engine.evaluateLines(["x = 2", "x = x + 1", "x = x + 1", "x ="])
        XCTAssertEqual(recurrence.last?.evaluation?.numericValue, 4)

        let units = engine.evaluateLines(["distance = 10 km to m", "distance / 2 ="])
        XCTAssertNil(units[0].evaluation)
        XCTAssertEqual(units[1].evaluation?.numericValue, 5000)
    }
}
