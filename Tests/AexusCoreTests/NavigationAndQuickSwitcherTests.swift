import XCTest
@testable import AexusCore

final class NavigationAndQuickSwitcherTests: XCTestCase {

    // MARK: - NoteNavigationHistory Tests

    func testNavigationHistoryVisitBackForwardAndDeduplication() {
        var history = NoteNavigationHistory(maxEntries: 10)
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        XCTAssertNil(history.currentNoteId)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.visit(a)
        history.visit(a) // consecutive duplicate ignored
        XCTAssertEqual(history.entries, [a])
        XCTAssertEqual(history.currentNoteId, a)
        XCTAssertFalse(history.canGoBack)

        history.visit(b)
        history.visit(c)
        XCTAssertEqual(history.entries, [a, b, c])
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        // Go back c -> b -> a
        XCTAssertEqual(history.goBack(), b)
        XCTAssertEqual(history.currentNoteId, b)
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        XCTAssertEqual(history.goBack(), a)
        XCTAssertFalse(history.canGoBack)
        XCTAssertTrue(history.canGoForward)
        XCTAssertNil(history.goBack())

        // Go forward a -> b, then branch to d (truncating c)
        XCTAssertEqual(history.goForward(), b)
        history.visit(d)
        XCTAssertEqual(history.entries, [a, b, d])
        XCTAssertEqual(history.currentNoteId, d)
        XCTAssertFalse(history.canGoForward)
    }

    func testNavigationHistorySkipsDeletedEntriesAndPrunes() {
        var history = NoteNavigationHistory(maxEntries: 10)
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        history.visit(a)
        history.visit(b)
        history.visit(c)
        history.visit(d)

        // Suppose b and c were deleted; going back from d skips directly to a
        let validIds: Set<UUID> = [a, d]
        XCTAssertTrue(history.canGoBack(validIds: validIds))
        XCTAssertEqual(history.goBack(validIds: validIds), a)
        XCTAssertFalse(history.canGoBack(validIds: validIds))
        XCTAssertTrue(history.canGoForward(validIds: validIds))
        XCTAssertEqual(history.goForward(validIds: validIds), d)

        // Prune collapses consecutive duplicates cleanly
        history.prune(keeping: validIds)
        XCTAssertEqual(history.entries, [a, d])
        XCTAssertEqual(history.currentNoteId, d)
    }

    func testNavigationHistoryRespectsMaxEntriesCap() {
        var history = NoteNavigationHistory(maxEntries: 3)
        let ids = (0..<6).map { _ in UUID() }
        for id in ids {
            history.visit(id)
        }
        XCTAssertEqual(history.entries.count, 3)
        XCTAssertEqual(history.entries, Array(ids.suffix(3)))
        XCTAssertEqual(history.currentNoteId, ids.last)
    }

    // MARK: - QuickSwitcherMatcher Tests

    func testQuickSwitcherRankingPrefersExactThenPrefixThenBoundaryThenFuzzy() {
        let exact = QuickSwitcherMatcher.score(query: "roadmap", title: "Roadmap")
        let prefix = QuickSwitcherMatcher.score(query: "roadmap", title: "Roadmap 2026")
        let boundary = QuickSwitcherMatcher.score(query: "roadmap", title: "Product Roadmap & Milestones")
        let substring = QuickSwitcherMatcher.score(query: "roadmap", title: "MyRoadmapNotes")
        let fuzzy = QuickSwitcherMatcher.score(query: "prms", title: "Product Roadmap Milestones")
        let miss = QuickSwitcherMatcher.score(query: "zzzz", title: "Product Roadmap")

        XCTAssertNotNil(exact)
        XCTAssertNotNil(prefix)
        XCTAssertNotNil(boundary)
        XCTAssertNotNil(substring)
        XCTAssertNotNil(fuzzy)
        XCTAssertNil(miss)

        XCTAssertGreaterThan(exact!, prefix!)
        XCTAssertGreaterThan(prefix!, boundary!)
        XCTAssertGreaterThan(boundary!, substring!)
        XCTAssertGreaterThan(substring!, fuzzy!)
    }

    func testQuickSwitcherMultiTokenTagsAndPinnedBoost() {
        let multi = QuickSwitcherMatcher.score(
            query: "budget math",
            title: "Monthly Budget",
            subtitle: "Personal",
            tags: ["math", "finance"]
        )
        XCTAssertNotNil(multi)

        let hashTagHit = QuickSwitcherMatcher.score(
            query: "#swift",
            title: "Architecture",
            tags: ["swift", "macos"]
        )
        let hashTagMiss = QuickSwitcherMatcher.score(
            query: "#swift",
            title: "Swift Notes",
            tags: ["notes"]
        )
        XCTAssertNotNil(hashTagHit)
        XCTAssertNil(hashTagMiss)

        let pinnedEmpty = QuickSwitcherMatcher.score(query: "", title: "Welcome", isPinned: true)
        let normalEmpty = QuickSwitcherMatcher.score(query: "", title: "Welcome", isPinned: false)
        XCTAssertGreaterThan(pinnedEmpty!, normalEmpty!)
    }

    // MARK: - Diagram Link Mutation Tests

    func testAddingAndRemovingNoteLinksRoundTripCleanly() {
        let sourceId = UUID()
        let targetA = UUID()
        let targetB = UUID()

        let folder = Folder(name: "Notes")
        let noteA = Note(id: targetA, folderId: folder.id, title: "Design Spec")
        let noteB = Note(id: targetB, folderId: folder.id, title: "Release Plan")

        var doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Overview")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Main thoughts.")])
            ])
        ])

        // Connect Overview -> Design Spec
        doc = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetA, targetTitle: "Design Spec")
        let links1 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(links1.map(\.targetNoteId), [targetA])

        // Adding duplicate link is idempotent
        let docDup = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetA, targetTitle: "Design Spec")
        XCTAssertEqual(docDup, doc)

        // Connect Overview -> Release Plan (appends neatly on the same trailing "→ " line)
        doc = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetB, targetTitle: "Release Plan")
        let links2 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(Set(links2.map(\.targetNoteId)), Set([targetA, targetB]))

        // Disconnect Design Spec keeps Release Plan intact
        doc = LinkAndTagParser.removingNoteLink(from: doc, targetId: targetA, targetTitle: "Design Spec")
        let links3 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(links3.map(\.targetNoteId), [targetB])

        // Disconnect Release Plan removes the trailing "→ " line completely, preserving original body text
        doc = LinkAndTagParser.removingNoteLink(from: doc, targetId: targetB, targetTitle: "Release Plan")
        let links4 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertTrue(links4.isEmpty)
        let plain = LinkAndTagParser.renderPlainText(from: doc)
        XCTAssertTrue(plain.contains("Overview"))
        XCTAssertTrue(plain.contains("Main thoughts."))
        XCTAssertFalse(plain.contains("→"))
    }
}
