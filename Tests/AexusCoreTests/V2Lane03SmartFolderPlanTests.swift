import XCTest
import Foundation
@testable import AexusCore

final class V2Lane03SmartFolderPlanTests: XCTestCase {
    private func makePlan(
        _ rules: [SmartFolderRule],
        mode: SmartMatchMode = .all,
        at referenceDate: Date = Date()
    ) -> SmartFolderEvaluationPlan {
        SmartFolderEvaluationPlan(
            smartFolder: SmartFolder(name: "Projection", matchMode: mode, rules: rules),
            referenceDate: referenceDate
        )
    }

    func testUnknownInputsDifferFromKnownEmptyFacts() {
        let summary = NoteSummary(Note(folderId: UUID(), title: "Record"))
        let plan = makePlan([.textContains("needle"), .hasAttachments(.image)])
        let both: SmartFolderInputRequirements = [.plainText, .attachmentKinds]

        XCTAssertEqual(plan.requiredInputs, both)
        XCTAssertEqual(plan.decision(for: .init(summary: summary)), .needsInput(both))
        XCTAssertEqual(
            plan.decision(for: .init(summary: summary, plainText: "needle")),
            .needsInput(.attachmentKinds)
        )
        XCTAssertEqual(
            plan.decision(for: .init(summary: summary, plainText: "", attachmentKinds: [])),
            .doesNotMatch
        )
        XCTAssertEqual(
            plan.decision(for: .init(summary: summary, plainText: "needle", attachmentKinds: [])),
            .doesNotMatch
        )
        XCTAssertEqual(
            plan.decision(for: .init(summary: summary, plainText: "needle", attachmentKinds: [.image])),
            .matches
        )
    }

    func testKnownDecisionsResolveUnknownBodyInEitherRuleOrder() {
        let input = SmartFolderRuleInput(summary: NoteSummary(Note(folderId: UUID(), isPinned: false)))
        let allRules: [SmartFolderRule] = [.textContains("needle"), .isPinned(true)]
        let anyRules: [SmartFolderRule] = [.textContains("needle"), .isPinned(false)]

        for rules in [allRules, Array(allRules.reversed())] {
            XCTAssertEqual(makePlan(rules).decision(for: input), .doesNotMatch)
        }
        for rules in [anyRules, Array(anyRules.reversed())] {
            XCTAssertEqual(makePlan(rules, mode: .any).decision(for: input), .matches)
        }
    }

    func testLockedMixedRulesDoNotRequestOrMatchBodyFacts() {
        let locked = Note(folderId: UUID(), title: "needle", isPinned: true, isLocked: true)
        let summary = NoteSummary(locked)
        let rules: [SmartFolderRule] = [.isLocked(true), .textContains("needle")]
        let inputs = [
            SmartFolderRuleInput(summary: summary),
            SmartFolderRuleInput(summary: summary, plainText: "needle")
        ]

        for input in inputs {
            XCTAssertEqual(makePlan(rules).decision(for: input), .doesNotMatch)
            XCTAssertEqual(makePlan(rules, mode: .any).decision(for: input), .matches)
            XCTAssertEqual(
                makePlan([
                    .isLocked(false), .isPinned(true), .textContains("needle")
                ], mode: .any).decision(for: input),
                .doesNotMatch
            )
        }
    }

    func testChecklistFactsPreserveStaleFlagsAndScanLaterItems() {
        let folder = SmartFolder(name: "Checked", rules: [.checklist(.any), .checklist(.allChecked)])
        let plan = SmartFolderEvaluationPlan(smartFolder: folder)
        let cases: [(checks: [Bool], flag: Bool, expected: Bool)] = [
            ([], true, false),
            ([true, false], false, false),
            ([true, true], false, true)
        ]

        for item in cases {
            let note = Note(
                folderId: UUID(),
                document: NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: item.checks.map {
                        RichParagraph(style: .checklist, runs: [TextRun(text: "Item")], isChecked: $0)
                    })
                ]),
                hasChecklist: item.flag
            )
            let input = SmartFolderRuleInput(
                summary: NoteSummary(note),
                checklist: .init(hasAny: !item.checks.isEmpty, hasUnchecked: item.checks.contains(false))
            )
            let expected: SmartFolderDecision = item.expected ? .matches : .doesNotMatch

            XCTAssertEqual(plan.decision(for: input), expected)
            XCTAssertEqual(SmartFolderEvaluator.matches(note, smartFolder: folder), item.expected)
            XCTAssertTrue(SmartFolderEvaluator.matchesRule(
                .checklist(.any), note: note, noteAttachments: []
            ))
        }
    }

    func testAudioUsesEitherKnownSourceAndTracksOnlyMissingFacts() {
        let blank = Note(folderId: UUID())
        let summary = NoteSummary(blank)
        let folder = SmartFolder(name: "Audio", rules: [.hasAttachments(.audio)])
        let plan = SmartFolderEvaluationPlan(smartFolder: folder)
        let cases: [
            (segment: Bool?, kinds: Set<AttachmentKind>?, expected: SmartFolderDecision)
        ] = [
            (nil, nil, .needsInput([.audioSegment, .attachmentKinds])),
            (true, nil, .matches),
            (nil, [.audio], .matches),
            (false, nil, .needsInput(.attachmentKinds)),
            (nil, [], .needsInput(.audioSegment)),
            (false, [], .doesNotMatch)
        ]

        for item in cases {
            XCTAssertEqual(
                plan.decision(for: .init(
                    summary: summary,
                    hasAudioSegment: item.segment,
                    attachmentKinds: item.kinds
                )),
                item.expected
            )
        }

        let segmentNote = Note(
            folderId: blank.folderId,
            document: NoteDocument(segments: [
                .audio(id: UUID(), attachmentId: UUID(), duration: 1, transcript: nil)
            ])
        )
        let rowNote = Note(folderId: blank.folderId)
        let audio = Attachment(
            noteId: rowNote.id, kind: .audio,
            filename: "voice.m4a", mimeType: "audio/mp4",
            byteSize: 0, relativePath: "voice.m4a"
        )

        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(
                folder, notes: [segmentNote, rowNote, blank], attachments: [audio]
            ).map(\.id),
            [segmentNote.id, rowNote.id]
        )
    }

    func testRelativeDateCutoffsRemainFixedAndInclusive() {
        let reference = Date(timeIntervalSince1970: 1_700_000_000)
        let cutoff = reference.addingTimeInterval(-86_400)
        let boundary = Note(folderId: UUID(), createdAt: cutoff, updatedAt: cutoff)
        let rules: [SmartFolderRule] = [.createdWithinDays(1), .editedWithinDays(1)]
        let frozen = makePlan(rules, at: reference)
        let input = SmartFolderRuleInput(summary: NoteSummary(boundary))

        XCTAssertTrue(frozen.requiredInputs.isEmpty)
        XCTAssertEqual(frozen.decision(for: input), .matches)

        var beforeCreated = boundary
        beforeCreated.createdAt = cutoff.addingTimeInterval(-1)
        var beforeEdited = boundary
        beforeEdited.updatedAt = cutoff.addingTimeInterval(-1)
        for note in [beforeCreated, beforeEdited] {
            XCTAssertEqual(
                frozen.decision(for: .init(summary: NoteSummary(note))),
                .doesNotMatch
            )
        }

        let later = makePlan(rules, at: reference.addingTimeInterval(1))
        XCTAssertEqual(later.decision(for: input), .doesNotMatch)
        XCTAssertEqual(frozen.decision(for: input), .matches)
    }

    func testBatchDecisionsPreserveDuplicateIDsAndInputOrder() {
        let summary = NoteSummary(Note(folderId: UUID(), title: "Record"))
        let bodies: [String?] = ["needle", "", nil, "needle again"]
        let inputs = bodies.map { SmartFolderRuleInput(summary: summary, plainText: $0) }

        XCTAssertEqual(
            makePlan([.textContains("needle")]).decisions(for: inputs),
            [.matches, .doesNotMatch, .needsInput(.plainText), .matches]
        )
    }

    func testFullNoteAPIsAgreeAndRetainSingleRuleDeletionPolicy() {
        let folderID = UUID()
        let first = Note(
            folderId: folderID, title: "First",
            document: .fromPlainText("First\nneedle payload"),
            plainText: "First\nneedle payload"
        )
        let second = Note(
            folderId: folderID, title: "Second",
            document: .fromPlainText("Second\nanother needle"),
            plainText: "Second\nanother needle"
        )
        let miss = Note(folderId: folderID, title: "Miss")
        var deleted = first
        deleted.id = UUID()
        deleted.isDeleted = true

        let notes = [second, miss, first, deleted, second]
        let folder = SmartFolder(name: "Full API", rules: [.textContains("needle")])
        let plan = SmartFolderEvaluationPlan(smartFolder: folder)
        let projected = notes.map {
            SmartFolderRuleInput(summary: NoteSummary($0), plainText: $0.plainText)
        }
        let decisions = plan.decisions(for: projected)

        XCTAssertEqual(
            decisions,
            [.matches, .doesNotMatch, .matches, .doesNotMatch, .matches]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(folder, notes: notes, attachments: []),
            [second, first, second]
        )
        for (note, decision) in zip(notes, decisions) {
            XCTAssertEqual(
                SmartFolderEvaluator.matches(note, smartFolder: folder),
                decision == .matches
            )
        }

        // The existing single-rule API leaves deletion filtering to its caller.
        XCTAssertTrue(SmartFolderEvaluator.matchesRule(
            .textContains("needle"), note: deleted, noteAttachments: []
        ))
    }
}
