import XCTest
import SwiftUI
@testable import AexusStudy
import AexusCore

final class StudyRepositoryAndFSRSTests: XCTestCase {

    // MARK: - Helpers

    private func makeInMemoryRepository() throws -> (DatabaseManager, StudyRepository) {
        let db = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
        let repo = StudyRepository(database: db)
        return (db, repo)
    }

    // MARK: - 1. StudyModels & Normalized Geometry Tests

    func testNormalizedRectViewAndPDFCoordinateRoundTrips() {
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let original = StudyNormalizedRect(x: 0.10, y: 0.20, width: 0.40, height: 0.15)
        XCTAssertTrue(original.isValid)

        let pdfRect = original.pdfPageRect(in: pageBounds)
        XCTAssertEqual(pdfRect.minX, 61.2, accuracy: 1e-4)
        XCTAssertEqual(pdfRect.minY, 0.65 * 792.0, accuracy: 1e-4)
        XCTAssertEqual(pdfRect.width, 0.40 * 612.0, accuracy: 1e-4)
        XCTAssertEqual(pdfRect.height, 0.15 * 792.0, accuracy: 1e-4)

        let roundTripped = StudyNormalizedRect.fromPDFPageRect(pdfRect, in: pageBounds)
        XCTAssertEqual(roundTripped.x, original.x, accuracy: 1e-6)
        XCTAssertEqual(roundTripped.y, original.y, accuracy: 1e-6)
        XCTAssertEqual(roundTripped.width, original.width, accuracy: 1e-6)
        XCTAssertEqual(roundTripped.height, original.height, accuracy: 1e-6)

        let container = CGSize(width: 1000, height: 800)
        let viewRect = original.viewRect(in: container)
        let fromView = StudyNormalizedRect.fromViewRect(viewRect, in: container)
        XCTAssertEqual(fromView.x, original.x, accuracy: 1e-6)
        XCTAssertEqual(fromView.y, original.y, accuracy: 1e-6)
        XCTAssertEqual(fromView.width, original.width, accuracy: 1e-6)
        XCTAssertEqual(fromView.height, original.height, accuracy: 1e-6)
        XCTAssertTrue(original.contains(x: 0.25, y: 0.25))
        XCTAssertFalse(original.contains(x: 0.85, y: 0.85))

        let overflow = StudyNormalizedRect(x: -0.2, y: 0.8, width: 0.9, height: 0.5).clamped
        XCTAssertEqual(overflow.x, 0.0, accuracy: 1e-6)
        XCTAssertEqual(overflow.y, 0.8, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(overflow.maxX, 1.0 + 1e-9)
        XCTAssertLessThanOrEqual(overflow.maxY, 1.0 + 1e-9)
    }

    func testStudyModelEnumsPaletteAndMetadataCodable() throws {
        XCTAssertEqual(StudyDocumentFormat.infer(fromPath: "/tmp/paper.pdf"), .pdf)
        XCTAssertEqual(StudyDocumentFormat.infer(fromPath: "/tmp/book.EPUB"), .epub)
        XCTAssertEqual(StudyDocumentFormat.infer(fromPath: "/tmp/notes.md"), .markdown)
        XCTAssertEqual(StudyDocumentFormat.infer(fromPath: "/tmp/readme.txt"), .text)

        XCTAssertEqual(StudyPaperTone.fromStorageString("pure"), .paper)
        XCTAssertEqual(StudyPaperTone.fromStorageString("warm"), .sepia)
        XCTAssertEqual(StudyPaperTone.fromStorageString("night"), .dark)

        XCTAssertEqual(StudyHighlightPalette.normalizedHex("green"), "#34C759")
        XCTAssertEqual(StudyHighlightPalette.normalizedHex("teal"), "#00C7BE")
        XCTAssertEqual(StudyHighlightPalette.swatches.count, 8)

        var doc = StudyDocument(title: "Attention Is All You Need", filePath: "/tmp/attention.pdf", pageCount: 15)
        let bookmark = StudyBookmark(pageIndex: 3, label: "Scaled Dot-Product Attention")
        doc.metadata = StudyDocumentMetadata(
            author: "Vaswani et al.",
            publisher: "NeurIPS",
            summary: "Transformer architecture",
            bookmarks: [bookmark],
            tags: ["deep-learning", "nlp"],
            customValues: ["year": "2017"]
        )
        XCTAssertEqual(doc.metadata.author, "Vaswani et al.")
        XCTAssertEqual(doc.metadata.bookmarks.count, 1)
        XCTAssertEqual(doc.metadata.bookmarks.first?.pageIndex, 3)

        let strData = Data(#""good""#.utf8)
        let intData = Data("4".utf8)
        XCTAssertEqual(try JSONDecoder().decode(FlashcardRating.self, from: strData), .good)
        XCTAssertEqual(try JSONDecoder().decode(FlashcardRating.self, from: intData), .easy)
    }

    // MARK: - 2. StudyRepository Full CRUD, Tree Integrity & Cascade Tests

    func testReparentAndMergeRejectPersistedAncestorCycleWithoutChangingExcerpts() throws {
        let (database, repo) = try makeInMemoryRepository()
        let doc = try repo.createDocument(title: "Legacy outline", filePath: "/tmp/legacy.pdf")
        let ancestor = try repo.createExcerpt(StudyExcerpt(documentId: doc.id))
        let child = try repo.createExcerpt(StudyExcerpt(documentId: doc.id, parentId: ancestor.id))
        let primary = try repo.createExcerpt(StudyExcerpt(documentId: doc.id, parentId: child.id))
        let secondary = try repo.createExcerpt(StudyExcerpt(documentId: doc.id, quoteText: "Keep this card"))

        // Reproduce a persisted cycle above the primary without passing through outline validation.
        _ = try database.inTransaction { conn in
            try conn.run(
                "UPDATE study_excerpts SET parent_id = ? WHERE id = ?",
                params: [.uuid(child.id), .uuid(ancestor.id)]
            )
        }
        let before = Set(try repo.fetchExcerpts(documentId: doc.id))

        XCTAssertThrowsError(try repo.reparentExcerpt(id: secondary.id, newParentId: child.id))
        XCTAssertEqual(Set(try repo.fetchExcerpts(documentId: doc.id)), before)

        let finished = expectation(description: "Merge returns when an ancestor repeats")
        DispatchQueue.global().async {
            do {
                _ = try repo.mergeExcerpts(primaryId: primary.id, secondaryIds: [secondary.id])
                XCTFail("Expected the cyclic merge to roll back")
            } catch DatabaseError.invalidData {
                // A cycle must fail through the repository's invalid-data path.
            } catch {
                XCTFail("Unexpected merge failure: \(error)")
            }
            finished.fulfill()
        }
        guard XCTWaiter.wait(for: [finished], timeout: 5) == .completed else {
            XCTFail("Merge did not finish while traversing a persisted ancestor cycle")
            return
        }
        XCTAssertEqual(Set(try repo.fetchExcerpts(documentId: doc.id)), before)
    }

    func testDocumentAndExcerptHierarchyMergeSearchAndCascade() throws {
        let (_, repo) = try makeInMemoryRepository()

        let doc = try repo.createDocument(
            title: "Computational Cognitive Neuroscience",
            filePath: "/tmp/ccn.pdf",
            format: .pdf,
            pageCount: 42,
            paperTone: .sepia,
            folderId: UUID()
        )
        XCTAssertNil(doc.folderId)
        XCTAssertEqual(doc.pageCount, 42)
        XCTAssertEqual(doc.paperTone, .sepia)

        try repo.updateReadingPosition(
            documentId: doc.id,
            currentPage: 12,
            readingProgress: 0.30,
            paperTone: .dark
        )
        let reloadedDoc = try XCTUnwrap(repo.fetchDocument(id: doc.id))
        XCTAssertEqual(reloadedDoc.currentPage, 12)
        XCTAssertEqual(reloadedDoc.readingProgress, 0.30, accuracy: 1e-6)
        XCTAssertEqual(reloadedDoc.paperTone, .dark)

        let rootA = try repo.createExcerpt(
            StudyExcerpt(
                documentId: doc.id,
                kind: .text,
                pageIndex: 2,
                rect: StudyNormalizedRect(x: 0.12, y: 0.18, width: 0.72, height: 0.08),
                quoteText: "Hippocampal replay consolidates episodic traces.",
                cardTitle: "Hippocampal Consolidation",
                commentText: "Core systems consolidation mechanism",
                colorHex: "yellow",
                tags: ["#Memory", "memory", "Hippocampus"]
            )
        )
        XCTAssertEqual(rootA.tags, ["Memory", "Hippocampus"])
        XCTAssertEqual(rootA.colorHex, "#FFD60A")

        let childB = try repo.createExcerpt(
            StudyExcerpt(
                documentId: doc.id,
                parentId: rootA.id,
                kind: .rectSnapshot,
                pageIndex: 3,
                rect: StudyNormalizedRect(x: 0.2, y: 0.3, width: 0.5, height: 0.25),
                quoteText: "Sharp-wave ripples (80-200 Hz)",
                cardTitle: "SWR Diagram",
                colorHex: "#007AFF",
                tags: ["Electrophysiology"],
                snapshotImagePath: "/tmp/swr.png"
            )
        )
        let grandC = try repo.createExcerpt(
            StudyExcerpt(
                documentId: doc.id,
                parentId: childB.id,
                kind: .noteCard,
                pageIndex: 4,
                commentText: "Compare awake vs sleep replay",
                colorHex: "#34C759"
            )
        )
        let siblingD = try repo.createExcerpt(
            StudyExcerpt(
                documentId: doc.id,
                kind: .text,
                pageIndex: 5,
                quoteText: "Prefrontal cortex indexes schema representations.",
                cardTitle: "PFC Schema",
                commentText: "Complementary learning systems",
                colorHex: "#FFD60A",
                tags: ["Schema"]
            )
        )

        XCTAssertThrowsError(try repo.reparentExcerpt(id: rootA.id, newParentId: grandC.id))
        XCTAssertThrowsError(
            try repo.reorderExcerpts([
                StudyExcerptOrderUpdate(id: rootA.id, parentId: rootA.id, sortOrder: 0)
            ])
        )

        let yellowHits = try repo.searchExcerpts(query: "", documentId: doc.id, colorHex: "#FFD60A")
        XCTAssertEqual(yellowHits.count, 2)

        let swrHits = try repo.searchExcerpts(query: "ripples 200", documentId: doc.id)
        XCTAssertEqual(swrHits.map(\.id), [childB.id])

        let tagHits = try repo.searchExcerpts(query: "", documentId: doc.id, tag: "#hippocampus")
        XCTAssertEqual(tagHits.map(\.id), [rootA.id])

        let merged = try repo.mergeExcerpts(primaryId: rootA.id, secondaryIds: [siblingD.id])
        XCTAssertTrue(merged.quoteText.contains("Hippocampal replay"))
        XCTAssertTrue(merged.quoteText.contains("Prefrontal cortex"))
        XCTAssertTrue(merged.tags.contains("Schema"))
        XCTAssertNil(try repo.fetchExcerpt(id: siblingD.id))

        try repo.deleteExcerpt(id: childB.id, deleteSubtree: false)
        let promotedGrandC = try XCTUnwrap(repo.fetchExcerpt(id: grandC.id))
        XCTAssertEqual(promotedGrandC.parentId, rootA.id)

        let stroke1 = StudyInkStroke(
            documentId: doc.id,
            pageIndex: 2,
            tool: .pen,
            colorHex: "#FF3B30",
            points: [
                StudyInkPoint(x: 0.1, y: 0.2, pressure: 0.4),
                StudyInkPoint(x: 0.4, y: 0.6, pressure: 0.9)
            ]
        )
        try repo.saveInkStroke(stroke1)
        XCTAssertEqual(try repo.fetchInkStrokes(documentId: doc.id, pageIndex: 2).count, 1)
        XCTAssertNotNil(stroke1.boundingBox)

        let replacementStroke = StudyInkStroke(
            documentId: doc.id,
            pageIndex: 2,
            tool: .highlighter,
            colorHex: "#FFD60A",
            points: [StudyInkPoint(x: 0.2, y: 0.2), StudyInkPoint(x: 0.8, y: 0.2)]
        )
        try repo.replacePageInkStrokes(documentId: doc.id, pageIndex: 2, strokes: [replacementStroke])
        let page2Strokes = try repo.fetchInkStrokes(documentId: doc.id, pageIndex: 2)
        XCTAssertEqual(page2Strokes.map(\.id), [replacementStroke.id])

        let generatedCards = try repo.generateFlashcardsFromExcerpts([merged], deckName: "Neuro")
        XCTAssertFalse(generatedCards.isEmpty)
        let duplicateRun = try repo.generateFlashcardsFromExcerpts([merged], deckName: "Neuro")
        XCTAssertTrue(duplicateRun.isEmpty)

        let breakdown = try repo.fetchMasteryBreakdown(documentId: doc.id)
        XCTAssertEqual(breakdown.totalCount, generatedCards.count)
        XCTAssertEqual(breakdown.newCount, generatedCards.count)

        let deckSummaries = try repo.fetchDeckSummaries()
        XCTAssertEqual(deckSummaries.first?.deckName, "Neuro")

        try repo.deleteExcerpt(id: rootA.id, deleteSubtree: true)
        XCTAssertTrue(try repo.fetchExcerpts(documentId: doc.id).isEmpty)
        let survivingCards = try repo.fetchAllFlashcards(documentId: doc.id)
        XCTAssertEqual(survivingCards.count, generatedCards.count)
        XCTAssertNil(survivingCards.first?.excerptId)

        try repo.deleteDocument(id: doc.id)
        XCTAssertTrue(try repo.fetchInkStrokes(documentId: doc.id).isEmpty)
        XCTAssertTrue(try repo.fetchAllFlashcards(documentId: doc.id).isEmpty)
    }

    // MARK: - 3. FSRSScheduler Mathematical Monotonicity & Boundary Tests

    func testFSRSMathematicalCurvesAndStrictRatingMonotonicity() {
        let scheduler = FSRSScheduler.standard
        let now = Date(timeIntervalSince1970: 1_750_000_000)

        for s in [1.0, 3.173, 15.0, 90.0] {
            XCTAssertEqual(scheduler.retrievability(stability: s, elapsedDays: 0.0), 1.0, accuracy: 1e-9)
            XCTAssertEqual(scheduler.retrievability(stability: s, elapsedDays: s), 0.90, accuracy: 1e-6)
            XCTAssertLessThan(
                scheduler.retrievability(stability: s, elapsedDays: s * 2.0),
                scheduler.retrievability(stability: s, elapsedDays: s)
            )
        }

        let sAgain = scheduler.initialStability(for: .again)
        let sHard = scheduler.initialStability(for: .hard)
        let sGood = scheduler.initialStability(for: .good)
        let sEasy = scheduler.initialStability(for: .easy)
        XCTAssertLessThan(sAgain, sHard)
        XCTAssertLessThan(sHard, sGood)
        XCTAssertLessThan(sGood, sEasy)

        let dAgain = scheduler.initialDifficulty(for: .again)
        let dHard = scheduler.initialDifficulty(for: .hard)
        let dGood = scheduler.initialDifficulty(for: .good)
        let dEasy = scheduler.initialDifficulty(for: .easy)
        XCTAssertGreaterThan(dAgain, dHard)
        XCTAssertGreaterThan(dHard, dGood)
        XCTAssertGreaterThan(dGood, dEasy)
        XCTAssertGreaterThanOrEqual(dEasy, 1.0)
        XCTAssertLessThanOrEqual(dAgain, 10.0)

        let sampleCards: [StudyFlashcard] = [
            StudyFlashcard(front: "New Q", back: "A", state: .new, dueAt: now),
            StudyFlashcard(front: "Learn Q", back: "A", state: .learning, stability: 1.2, difficulty: 5.5, reps: 1, dueAt: now, lastReviewAt: now.addingTimeInterval(-600)),
            StudyFlashcard(front: "Review Q", back: "A", state: .review, stability: 8.5, difficulty: 5.0, reps: 4, dueAt: now, lastReviewAt: now.addingTimeInterval(-8.5 * 86_400)),
            StudyFlashcard(front: "Relearn Q", back: "A", state: .relearning, stability: 2.1, difficulty: 6.8, reps: 5, lapses: 1, dueAt: now, lastReviewAt: now.addingTimeInterval(-600))
        ]

        for sample in sampleCards {
            let previews = scheduler.previewAllRatings(for: sample, now: now)
            let pAgain = previews[.again]!
            let pHard = previews[.hard]!
            let pGood = previews[.good]!
            let pEasy = previews[.easy]!

            XCTAssertLessThan(pAgain.intervalSeconds, pHard.intervalSeconds, "State \(sample.state): Again < Hard failed")
            XCTAssertLessThan(pHard.intervalSeconds, pGood.intervalSeconds, "State \(sample.state): Hard < Good failed")
            XCTAssertLessThan(pGood.intervalSeconds, pEasy.intervalSeconds, "State \(sample.state): Good < Easy failed")
        }
    }

    func testFSRSLongHorizonSimulationLapsesAndFormatting() throws {
        let (_, repo) = try makeInMemoryRepository()
        let scheduler = FSRSScheduler(
            parameters: FSRSParameters(requestRetention: 0.90, maximumIntervalDays: 365.0)
        )
        var cursorDate = Date(timeIntervalSince1970: 1_750_000_000)
        var card = try repo.saveFlashcard(
            StudyFlashcard(front: "What is FSRS?", back: "Free Spaced Repetition Scheduler", dueAt: cursorDate)
        )

        let pattern: [FlashcardRating] = [
            .good, .good, .hard, .good, .easy, .again, .good, .good, .easy, .easy,
            .good, .again, .hard, .good, .good, .easy, .good, .good, .easy, .easy
        ]
        for rating in pattern {
            let outcome = try repo.recordFlashcardReview(
                card: card,
                rating: rating,
                scheduler: scheduler,
                now: cursorDate
            )
            card = outcome.card
            XCTAssertTrue(card.stability.isFinite && card.stability > 0)
            XCTAssertGreaterThanOrEqual(card.difficulty, 1.0)
            XCTAssertLessThanOrEqual(card.difficulty, 10.0)
            XCTAssertLessThanOrEqual(card.scheduledDays, 365.0)
            cursorDate = card.dueAt
        }

        XCTAssertEqual(card.reps, pattern.count)
        XCTAssertEqual(card.lapses, 2)
        XCTAssertEqual(card.state, .review)

        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 45), "<1m")
        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 600), "10m")
        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 3 * 3600), "3h")
        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 4 * 86_400), "4d")
        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 42 * 86_400), "1.4mo")
        XCTAssertEqual(FSRSScheduler.formatInterval(seconds: 438 * 86_400), "1.2y")
    }

    // MARK: - 4. ClozeParser Multi-Blank, Unicode Safety & Auto-Split Tests

    func testClozeParserMultiGroupSplittingAndUnicodeSafety() {
        let raw = "🧠 海马体通过 {{c1::长时程增强 (LTP)::突触机制}} 将短期信息转化为 {{c2::新皮层::脑区}} 长期记忆，并依赖 {{c1::NMDA 受体}} 激活 🎯。"
        let parsed = ClozeParser.parse(raw)

        XCTAssertTrue(parsed.hasCloze)
        XCTAssertEqual(parsed.groups, ["c1", "c2"])
        XCTAssertEqual(parsed.tokens.count, 3)
        XCTAssertEqual(
            parsed.plainText,
            "🧠 海马体通过 长时程增强 (LTP) 将短期信息转化为 新皮层 长期记忆，并依赖 NMDA 受体 激活 🎯。"
        )

        let cards = ClozeParser.expandToFlashcards(text: raw, deckName: "Neuroscience")
        XCTAssertEqual(cards.count, 2)

        XCTAssertTrue(cards[0].front.contains("[突触机制]"))
        XCTAssertTrue(cards[0].front.contains("[…]"))
        XCTAssertTrue(cards[0].front.contains("新皮层"))
        XCTAssertFalse(cards[0].front.contains("[脑区]"))

        XCTAssertTrue(cards[1].front.contains("长时程增强 (LTP)"))
        XCTAssertTrue(cards[1].front.contains("NMDA 受体"))
        XCTAssertTrue(cards[1].front.contains("[脑区]"))

        let unrevealedSegs = ClozeParser.segments(for: parsed, revealedGroups: [])
        let blankCount = unrevealedSegs.filter {
            if case .blank(_, _, _, _, let revealed, _) = $0 { return !revealed }
            return false
        }.count
        XCTAssertEqual(blankCount, 3)

        let c1RevealedSegs = ClozeParser.segments(for: parsed, revealedGroups: ["c1"])
        let remainingHidden = c1RevealedSegs.filter {
            if case .blank(_, _, _, _, let revealed, _) = $0 { return !revealed }
            return false
        }.count
        XCTAssertEqual(remainingHidden, 1)
    }

    func testClozeSelectionWrappingAutoClozeAndReviewViewInitializers() throws {
        let sentence = "The mitochondria synthesize ATP via oxidative phosphorylation."
        let nsRange = (sentence as NSString).range(of: "ATP")
        let wrapped1 = ClozeParser.wrapSelection(in: sentence, nsRange: nsRange, hint: "energy currency")
        XCTAssertEqual(wrapped1?.group, "c1")
        XCTAssertEqual(
            wrapped1?.updatedText,
            "The mitochondria synthesize {{c1::ATP::energy currency}} via oxidative phosphorylation."
        )

        if let firstText = wrapped1?.updatedText {
            let range2 = (firstText as NSString).range(of: "mitochondria")
            let wrapped2 = ClozeParser.wrapSelection(in: firstText, nsRange: range2)
            XCTAssertEqual(wrapped2?.group, "c2")
            XCTAssertEqual(ClozeParser.parse(wrapped2?.updatedText ?? "").groups.sorted(), ["c1", "c2"])
        }

        let autoEn = ClozeParser.autoCloze(from: "Working memory capacity is bounded by prefrontal recurrent circuits.")
        XCTAssertTrue(ClozeParser.parse(autoEn).hasCloze)

        let autoZh = ClozeParser.autoCloze(from: "间隔重复的核心原理是在遗忘临界点前主动提取记忆痕迹。")
        XCTAssertTrue(ClozeParser.parse(autoZh).hasCloze)

        let (_, repo) = try makeInMemoryRepository()
        let controlledView = StudyFlashcardReviewView(
            flashcards: [StudyFlashcard(front: "Q", back: "A")],
            onGradeCard: { _, _, _ in }
        )
        let repoView = StudyFlashcardReviewView(repository: repo)
        XCTAssertNotNil(controlledView)
        XCTAssertNotNil(repoView)
    }

    // MARK: - 5. End-to-End StudyStore + Sample PDF + Excerpts + FSRS Integration Test

    @MainActor
    func testStudyStoreEndToEndSampleSeedAndFlashcardWorkflow() throws {
        let db = try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusStudyM3Tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StudyStore(database: db, storageRootURL: tempDir)
        store.bootstrapIfNeeded()

        // Generate built-in sample academic PDF + seeded excerpts & flashcards
        store.createSampleStudyDocument()
        XCTAssertFalse(store.documents.isEmpty)
        XCTAssertFalse(store.excerpts.isEmpty)
        XCTAssertFalse(store.allFlashcards.isEmpty)

        let initialDue = store.dueFlashcardCount
        XCTAssertGreaterThan(initialDue, 0)

        // Grade the first flashcard with Easy so it graduates into future review
        let firstCard = try XCTUnwrap(store.allFlashcards.first)
        store.gradeFlashcard(cardId: firstCard.id, rating: .easy)

        let updatedCard = try XCTUnwrap(store.allFlashcards.first(where: { $0.id == firstCard.id }))
        XCTAssertEqual(updatedCard.state, .review)
        XCTAssertGreaterThan(updatedCard.scheduledDays, 0)
        XCTAssertEqual(updatedCard.reps, 1)
    }
}
