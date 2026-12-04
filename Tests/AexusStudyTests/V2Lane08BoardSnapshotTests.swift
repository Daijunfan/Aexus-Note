import XCTest
import CoreGraphics
import AexusCore
@testable import AexusStudy

final class V2Lane08BoardSnapshotTests: XCTestCase {
    func testUnchangedInputsReuseOneSnapshot() {
        let cache = StudyBoardSnapshotCache()
        let nodes = [makeNode()]
        let first = cache.resolve(nodes: nodes, searchQuery: "", colorFilterHex: nil)
        let second = cache.resolve(nodes: nodes, searchQuery: "", colorFilterHex: nil)
        XCTAssertTrue(first === second)
        XCTAssertEqual(first.filteredNodes, nodes)
        XCTAssertEqual(first.layout.placements.map(\.node), nodes)
    }

    func testCompletePayloadChangesInvalidateEvenWhenGeometryIsUnchanged() {
        let cache = StudyBoardSnapshotCache()
        let id = UUID()
        let old = makeNode(
            id: id, title: "Before", quote: "Quote", comment: "Comment",
            tags: ["old"], hasSnapshot: true, snapshotPath: "/before.png", cloze: "Before"
        )
        let updated = makeNode(
            id: id, title: "After", quote: "Quote", comment: "Comment",
            color: "#FF2D55", tags: ["new"], hasSnapshot: true,
            snapshotPath: "/after.png", cloze: "After"
        )
        let first = cache.resolve(nodes: [old], searchQuery: "", colorFilterHex: nil)
        let second = cache.resolve(nodes: [updated], searchQuery: "", colorFilterHex: nil)
        XCTAssertFalse(first === second)
        XCTAssertEqual(first.layout.placements.map(\.frame), second.layout.placements.map(\.frame))
        XCTAssertEqual(second.filteredNodes, [updated])
        XCTAssertEqual(second.layout.placements.map(\.node), [updated])
    }

    func testFilteredChildBecomesRootWithoutLosingPayload() throws {
        let cache = StudyBoardSnapshotCache()
        let parent = makeNode(title: "Parent")
        let child = makeNode(
            parentId: parent.id, title: "Matched", quote: "Quote", comment: "Comment",
            color: "#FF2D55", tags: ["Tag"], hasSnapshot: true,
            snapshotPath: "/child.png", cloze: "Cloze"
        )
        let nodes = [parent, child]
        let snapshot = cache.resolve(nodes: nodes, searchQuery: " MATCHED ", colorFilterHex: "#ff2d55")
        XCTAssertEqual(snapshot.filteredNodes.count, 1)
        let root = try XCTUnwrap(snapshot.filteredNodes.first)
        XCTAssertNil(root.parentId)
        XCTAssertEqual(root.id, child.id)
        XCTAssertEqual(root.title, child.title)
        XCTAssertEqual(root.quoteText, child.quoteText)
        XCTAssertEqual(root.commentText, child.commentText)
        XCTAssertEqual(root.colorHex, child.colorHex)
        XCTAssertEqual(root.tags, child.tags)
        XCTAssertEqual(root.hasSnapshot, child.hasSnapshot)
        XCTAssertEqual(root.snapshotImagePath, child.snapshotImagePath)
        XCTAssertEqual(root.clozeSource, child.clozeSource)
        XCTAssertEqual(snapshot.layout.placements.map(\.node), [root])

        let changedFilter = cache.resolve(nodes: nodes, searchQuery: "", colorFilterHex: "#FFD60A")
        XCTAssertEqual(changedFilter.filteredNodes.map(\.id), [parent.id])
        let noMatches = cache.resolve(nodes: nodes, searchQuery: "absent", colorFilterHex: nil)
        XCTAssertTrue(noMatches.filteredNodes.isEmpty)
        XCTAssertNil(noMatches.fit(in: CGSize(width: 900, height: 760)))
    }

    func testFitPreservesUnroundedCenteringAndViewportGuards() throws {
        let parent = makeNode()
        let child = makeNode(parentId: parent.id, quote: "Quote", comment: "Comment")
        let snapshot = StudyBoardSnapshot(filteredNodes: [parent, child])
        let fit = try XCTUnwrap(snapshot.fit(in: CGSize(width: 360, height: 420)))
        // Frozen geometry: two columns spanning x=56...632 and y=56...190.
        XCTAssertEqual(Double(fit.zoom), 77.0 / 144.0, accuracy: 1e-12)
        XCTAssertEqual(Double(fit.pan.width), -71.0 / 18.0, accuracy: 1e-10)
        XCTAssertEqual(Double(fit.pan.height), 6923.0 / 48.0, accuracy: 1e-10)
        XCTAssertNotEqual(fit.zoom, 0.53)
        XCTAssertNil(snapshot.fit(in: CGSize(width: 40, height: 420)))
        XCTAssertNil(snapshot.fit(in: CGSize(width: 360, height: 40)))
        XCTAssertNil(StudyBoardSnapshot(filteredNodes: []).fit(in: CGSize(width: 900, height: 760)))
    }

    func testReplacingInputReleasesPreviousCacheEntry() {
        let cache = StudyBoardSnapshotCache()
        weak var previous: StudyBoardSnapshot?
        do {
            let snapshot = cache.resolve(nodes: [makeNode()], searchQuery: "", colorFilterHex: nil)
            previous = snapshot
            XCTAssertNotNil(previous)
        }
        _ = cache.resolve(nodes: [], searchQuery: "", colorFilterHex: nil)
        XCTAssertNil(previous)
    }

    private func makeNode(
        id: UUID = UUID(),
        parentId: UUID? = nil,
        title: String = "Card",
        quote: String = "",
        comment: String = "",
        color: String = "#FFD60A",
        tags: [String] = [],
        hasSnapshot: Bool = false,
        snapshotPath: String? = nil,
        cloze: String? = nil
    ) -> AexusCore.StudyTreeNodeInput {
        AexusCore.StudyTreeNodeInput(
            id: id, parentId: parentId, title: title, quoteText: quote,
            commentText: comment, pageIndex: 0, colorHex: color, tags: tags,
            sortOrder: 0, isCollapsed: false, hasSnapshot: hasSnapshot,
            snapshotImagePath: snapshotPath, clozeSource: cloze
        )
    }
}
