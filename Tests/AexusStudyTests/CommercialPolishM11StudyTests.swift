import XCTest
import SwiftUI
import AexusCore
@testable import AexusStudy

final class CommercialPolishM11StudyTests: XCTestCase {

    // MARK: - 1. Emoji + CJK + Multi-Scalar UTF-16 Cloze Parser & Context Isolation

    func testUnicodeEmojiAndCJKMultiClozeSplittingWithoutUTF16OffsetCorruption() {
        let passage = "🧬 线粒体通过 {{c1::氧化磷酸化::核心代谢途径}} 合成 {{c2::ATP}}，而 🧑‍🔬 实验组在 {{37°C}} 下活性最高。"
        let parsed = ClozeParser.parse(passage)

        XCTAssertTrue(parsed.hasCloze)
        // `{{37°C}}` normalizes to `c1`, so distinct groups are `["c1", "c2"]`
        XCTAssertEqual(parsed.groups, ["c1", "c2"])
        XCTAssertEqual(parsed.tokens.count, 3)
        XCTAssertEqual(
            parsed.plainText,
            "🧬 线粒体通过 氧化磷酸化 合成 ATP，而 🧑‍🔬 实验组在 37°C 下活性最高。"
        )

        // Masked front for c1 hides c1 tokens (using hint where present) while keeping c2 ("ATP") visible as context!
        let c1Masked = ClozeParser.renderMaskedFront(passage, activeGroup: "c1")
        XCTAssertEqual(
            c1Masked,
            "🧬 线粒体通过 [核心代谢途径] 合成 ATP，而 🧑‍🔬 实验组在 […] 下活性最高。"
        )

        // Masked front for c2 hides only c2 ("ATP") while revealing c1 ("氧化磷酸化" and "37°C")!
        let c2Masked = ClozeParser.renderMaskedFront(passage, activeGroup: "c2")
        XCTAssertEqual(
            c2Masked,
            "🧬 线粒体通过 氧化磷酸化 合成 […]，而 🧑‍🔬 实验组在 37°C 下活性最高。"
        )

        // Automatic multi-card expansion produces 2 cards (one per group)
        let cards = ClozeParser.expandToFlashcards(text: passage, extraBack: "细胞生物学第 4 章", deckName: "Bio")
        XCTAssertEqual(cards.count, 2)
        XCTAssertTrue(cards[0].back.contains("氧化磷酸化 · 37°C"))
        XCTAssertTrue(cards[0].back.contains("细胞生物学第 4 章"))
        XCTAssertTrue(cards[1].back.contains("Answer: ATP"))
    }

    // MARK: - 2. FSRS v5 Mathematical Identity & NaN/Infinity Parameter Resilience

    func testFSRSMathematicalForgettingIdentityMonotonicityAndParameterClamping() {
        let scheduler = FSRSScheduler.standard

        // By definition of FSRS-4.5/5 stability S (days until R drops to 90%): R(t = S, S) == 0.90
        for stability in [0.5, 3.173, 15.69, 90.0] {
            let rAtS = scheduler.retrievability(stability: stability, elapsedDays: stability)
            XCTAssertEqual(rAtS, 0.90, accuracy: 1e-6)
        }
        XCTAssertEqual(scheduler.retrievability(stability: 10.0, elapsedDays: 0.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(scheduler.retrievability(stability: 0.0, elapsedDays: 5.0), 0.0, accuracy: 1e-9)

        // Initial stability must strictly increase across Again < Hard < Good < Easy
        let sAgain = scheduler.initialStability(for: .again)
        let sHard = scheduler.initialStability(for: .hard)
        let sGood = scheduler.initialStability(for: .good)
        let sEasy = scheduler.initialStability(for: .easy)
        XCTAssertLessThan(sAgain, sHard)
        XCTAssertLessThan(sHard, sGood)
        XCTAssertLessThan(sGood, sEasy)

        // Malformed / NaN parameters clamp safely without propagating NaN
        let malformed = FSRSParameters(weights: [1.0, 2.0], requestRetention: .nan, maximumIntervalDays: -.infinity)
        XCTAssertEqual(malformed.weights.count, 19)
        XCTAssertEqual(malformed.requestRetention, 0.90, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(malformed.maximumIntervalDays, 1.0)
    }

    // MARK: - 3. StudyOutlineTreeEngine Cycle Protection & Ancestor-Preserving Filter

    func testOutlineTreeEngineBreaksMultiNodeCyclesAndPreservesFilteredAncestors() {
        let idA = UUID()
        let idB = UUID()
        let idC = UUID()
        let idSelf = UUID()
        let idRoot = UUID()
        let idLeaf = UUID()

        // Construct a corrupted 3-cycle (A -> B -> C -> A), a self-loop (idSelf -> idSelf), and a valid tree (Root -> Leaf)
        let nodes: [StudyTreeNodeInput] = [
            StudyTreeNodeInput(id: idA, parentId: idC, title: "Cycle A", quoteText: "", commentText: "", pageIndex: 0, colorHex: "yellow", tags: [], sortOrder: 0, isCollapsed: false),
            StudyTreeNodeInput(id: idB, parentId: idA, title: "Cycle B", quoteText: "", commentText: "", pageIndex: 1, colorHex: "green", tags: [], sortOrder: 1, isCollapsed: false),
            StudyTreeNodeInput(id: idC, parentId: idB, title: "Cycle C", quoteText: "", commentText: "", pageIndex: 2, colorHex: "blue", tags: [], sortOrder: 2, isCollapsed: false),
            StudyTreeNodeInput(id: idSelf, parentId: idSelf, title: "Self Loop", quoteText: "", commentText: "", pageIndex: 3, colorHex: "pink", tags: [], sortOrder: 3, isCollapsed: false),
            StudyTreeNodeInput(id: idRoot, parentId: nil, title: "Chapter 1", quoteText: "", commentText: "", pageIndex: 4, colorHex: "yellow", tags: ["ch1"], sortOrder: 4, isCollapsed: true),
            StudyTreeNodeInput(id: idLeaf, parentId: idRoot, title: "Deep Theorem", quoteText: "Key proof", commentText: "", pageIndex: 5, colorHex: "#AF52DE", tags: ["important"], sortOrder: 0, isCollapsed: false)
        ]

        // 1. Unfiltered flattening terminates in O(N log N) without infinite recursion; collapsed root hides leaf
        let flatAll = StudyOutlineTreeEngine.buildFlatOutline(nodes: nodes)
        let renderedIds = Set(flatAll.map(\.id))
        XCTAssertTrue(renderedIds.contains(idA))
        XCTAssertTrue(renderedIds.contains(idB))
        XCTAssertTrue(renderedIds.contains(idC))
        XCTAssertTrue(renderedIds.contains(idSelf))
        XCTAssertTrue(renderedIds.contains(idRoot))
        XCTAssertFalse(renderedIds.contains(idLeaf), "Collapsed root should hide child when no filter is active")

        // 2. Filtering by leaf's tag/color/query automatically expands & preserves its ancestor `Chapter 1`!
        let filtered = StudyOutlineTreeEngine.buildFlatOutline(
            nodes: nodes,
            searchQuery: "Theorem",
            colorHexFilter: "purple",
            tagFilter: "#important"
        )
        XCTAssertEqual(filtered.map(\.id), [idRoot, idLeaf])
        XCTAssertEqual(filtered[0].depth, 0)
        XCTAssertEqual(filtered[1].depth, 1)
    }
}
