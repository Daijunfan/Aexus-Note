import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02SmartFolderSnapshotTests: XCTestCase {
    private var directory: URL!
    private var database: DatabaseManager!
    private var notes: NoteRepository!
    private let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane02SmartFolders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try DatabaseManager(databaseURL: directory.appendingPathComponent("smart-folders.sqlite"))
        notes = NoteRepository(
            database: database,
            attachmentStore: AttachmentStore(
                baseURL: directory,
                attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
            )
        )
    }

    override func tearDownWithError() throws {
        notes = nil
        database = nil
        if let directory { try FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    func testStoredSnapshotMatchesLoadedEvaluatorAcrossRuleFamilies() throws {
        let folder = try notes.defaultNotesFolder()
        let otherFolder = try notes.createFolder(name: "Other")
        let unchecked = try notes.createNote(
            inFolder: folder.id, document: checklistDocument("Unchecked owner", checked: false)
        )
        let checked = try notes.createNote(
            inFolder: folder.id, document: checklistDocument("Checked owner", checked: true)
        )
        var recording = NoteDocument.fromPlainText("Recording owner")
        recording.segments.append(.audio(
            id: UUID(), attachmentId: UUID(), duration: 12, transcript: nil
        ))
        let audio = try notes.createNote(inFolder: folder.id, document: recording)
        let text = try notes.createNote(
            inFolder: folder.id, document: .fromPlainText("Text owner\nneedle [[Unresolved target]]")
        )
        let attached = try notes.createNote(inFolder: otherFolder.id, title: "Attachment owner")
        let sketch = try notes.createNote(inFolder: otherFolder.id, title: "Sketch metadata owner")
        let locked = try notes.createNote(inFolder: folder.id, title: "Locked owner")
        let deleted = try notes.createNote(inFolder: folder.id, title: "Deleted owner")
        let unknownKind = try saveAttachment(owner: attached.id, kind: .file)
        _ = try saveAttachment(owner: attached.id, kind: .pdf)
        _ = try saveAttachment(owner: checked.id, kind: .audio)
        let fixtures = [unchecked, checked, audio, text, attached, sketch, locked, deleted]

        try database.inTransaction { conn in
            for (index, note) in fixtures.enumerated() {
                try conn.run(
                    """
                    UPDATE notes SET created_at = ?, updated_at = ?, is_pinned = ?, is_quick_note = ?
                    WHERE id = ?;
                    """,
                    params: [
                        .date(referenceDate.addingTimeInterval(-Double(index + 1) * 86_400)),
                        .date(referenceDate.addingTimeInterval(-Double(index) * 1_000)),
                        .bool(index == 0), .bool(index == 2), .uuid(note.id)
                    ]
                )
            }
            try conn.run(
                "UPDATE notes SET has_checklist = 0 WHERE id = ?;", params: [.uuid(unchecked.id)]
            )
            try conn.run(
                "UPDATE notes SET tags_json = ? WHERE id = ?;",
                params: [.text("[\"work/project\"]"), .uuid(text.id)]
            )
            try conn.run(
                "UPDATE notes SET has_sketches = 1 WHERE id = ?;", params: [.uuid(sketch.id)]
            )
            try conn.run("UPDATE notes SET is_locked = 1 WHERE id = ?;", params: [.uuid(locked.id)])
            try conn.run("UPDATE notes SET is_deleted = 1 WHERE id = ?;", params: [.uuid(deleted.id)])
            try conn.run(
                "UPDATE attachments SET kind = 'future-attachment-kind' WHERE id = ?;",
                params: [.uuid(unknownKind.id)]
            )
        }

        let folders = [
            SmartFolder(name: "Any checklist", rules: [.checklist(.any)]),
            SmartFolder(name: "Unchecked", rules: [.checklist(.hasUnchecked)]),
            SmartFolder(name: "All checked", rules: [.checklist(.allChecked)]),
            SmartFolder(name: "Audio", rules: [.hasAttachments(.audio)]),
            SmartFolder(name: "PDF", rules: [.hasAttachments(.pdf)]),
            SmartFolder(name: "Unknown kind fallback", rules: [.hasAttachments(.file)]),
            SmartFolder(name: "Sketch", rules: [.hasAttachments(.sketch)]),
            SmartFolder(name: "Any attachment", rules: [.hasAttachments(nil)]),
            SmartFolder(name: "Body text", rules: [.textContains(" NEEDLE ")]),
            SmartFolder(name: "Title text", rules: [.textContains("Text owner")]),
            SmartFolder(name: "Hierarchical tag", rules: [.tag(" #WORK ")]),
            SmartFolder(name: "Created boundary", rules: [.createdWithinDays(3)]),
            SmartFolder(name: "Edited boundary", rules: [.editedWithinDays(0)]),
            SmartFolder(name: "Pinned", rules: [.isPinned(true)]),
            SmartFolder(name: "Locked", rules: [.isLocked(true)]),
            SmartFolder(name: "Quick", rules: [.isQuickNote(true)]),
            SmartFolder(name: "Links", rules: [.hasLinks(true)]),
            SmartFolder(name: "Folder", rules: [.inFolder(otherFolder.id)]),
            SmartFolder(name: "All predicates", rules: [.tag("work"), .textContains("needle")]),
            SmartFolder(
                name: "Locked or checklist", matchMode: .any,
                rules: [.isLocked(true), .checklist(.hasUnchecked)]
            ),
            SmartFolder(name: "No rules", rules: [])
        ]
        try assertLoadedParity(folders)
    }

    func testMetadataOverlayPreservesStructuralFieldsAndThumbnailSelection() throws {
        let folder = try notes.defaultNotesFolder()
        let otherFolder = try notes.createFolder(name: "Overlay supplied folder")
        let selected = try notes.createNote(inFolder: folder.id, title: "Stored selected owner")
        let unselected = try notes.createNote(inFolder: folder.id, title: "Stored unselected owner")
        let locked = try notes.createNote(inFolder: folder.id, title: "Stored locked owner")
        let selectedThumbnail = UUID()
        let suggestedThumbnail = UUID()
        let createdAt = referenceDate.addingTimeInterval(-86_400)
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE notes SET is_pinned = 1, is_quick_note = 1, sort_order = 73,
                    created_at = ?, updated_at = ?, thumbnail_attachment_id = ? WHERE id = ?;
                """,
                params: [.date(createdAt), .date(createdAt), .uuid(selectedThumbnail), .uuid(selected.id)]
            )
            try conn.run("UPDATE notes SET is_locked = 1 WHERE id = ?;", params: [.uuid(locked.id)])
        }
        let current = try XCTUnwrap(notes.fetchNote(id: selected.id))
        let persistedBeforeOverlay = try notes.fetchNoteSummaries()
        var draft = current
        draft.folderId = otherFolder.id
        draft.title = "Draft title"
        draft.snippet = "Draft snippet"
        draft.tags = ["draft/tag"]
        draft.hasChecklist = true
        draft.hasAttachments = true
        draft.hasTables = true
        draft.hasSketches = true
        draft.hasLinks = true
        draft.hasMath = true
        draft.wordCount = 41
        draft.characterCount = 231
        draft.updatedAt = referenceDate
        draft.thumbnailAttachmentId = suggestedThumbnail
        draft.isPinned = false
        draft.isQuickNote = false
        draft.isDeleted = true
        draft.deletedAt = referenceDate
        draft.createdAt = referenceDate
        draft.sortOrder = -90

        func overlay(for id: UUID) -> SmartFolderDraftOverlay {
            var value = draft
            value.id = id
            value.isLocked = false
            return SmartFolderDraftOverlay(
                input: SmartFolderRuleInput(summary: NoteSummary(value), plainText: "live needle"),
                replacesMetadata: true
            )
        }
        let contentFolder = SmartFolder(
            name: "Draft and stored metadata",
            rules: [.inFolder(folder.id), .isPinned(true), .isQuickNote(true), .tag("draft"), .textContains("needle")]
        )
        let lockedFolder = SmartFolder(name: "Locked", rules: [.isLocked(true)])
        let snapshot = try fetchSnapshot(
            [contentFolder, lockedFolder],
            overlays: [
                selected.id: overlay(for: selected.id),
                unselected.id: overlay(for: unselected.id),
                locked.id: overlay(for: locked.id)
            ]
        )
        let actual = try XCTUnwrap(snapshot.summaries.first { $0.id == selected.id })
        XCTAssertEqual(snapshot.persistedSummaries, persistedBeforeOverlay)
        XCTAssertEqual(actual.folderId, current.folderId)
        XCTAssertEqual(actual.isPinned, current.isPinned)
        XCTAssertEqual(actual.isQuickNote, current.isQuickNote)
        XCTAssertEqual(actual.isDeleted, current.isDeleted)
        XCTAssertEqual(actual.deletedAt, current.deletedAt)
        XCTAssertEqual(actual.isLocked, current.isLocked)
        XCTAssertEqual(actual.createdAt, current.createdAt)
        XCTAssertEqual(actual.sortOrder, current.sortOrder)
        XCTAssertEqual(actual.thumbnailAttachmentId, selectedThumbnail)
        XCTAssertEqual(actual.title, draft.title)
        XCTAssertEqual(actual.snippet, draft.snippet)
        XCTAssertEqual(actual.tags, draft.tags)
        XCTAssertEqual(actual.updatedAt, draft.updatedAt)
        XCTAssertEqual(actual.wordCount, draft.wordCount)
        XCTAssertEqual(actual.characterCount, draft.characterCount)
        XCTAssertTrue(actual.hasChecklist && actual.hasAttachments && actual.hasTables)
        XCTAssertTrue(actual.hasSketches && actual.hasLinks && actual.hasMath)
        let filled = try XCTUnwrap(snapshot.summaries.first { $0.id == unselected.id })
        XCTAssertEqual(filled.thumbnailAttachmentId, suggestedThumbnail)
        let lockedSummary = try XCTUnwrap(snapshot.summaries.first { $0.id == locked.id })
        XCTAssertTrue(lockedSummary.isLocked)
        XCTAssertTrue(lockedSummary.tags.isEmpty)
        XCTAssertTrue(lockedSummary.snippet.isEmpty)
        XCTAssertEqual(try matchedSummaries(snapshot, folder: contentFolder).map(\.id), [selected.id])
        XCTAssertEqual(try matchedSummaries(snapshot, folder: lockedFolder).map(\.id), [locked.id])
        XCTAssertEqual(try notes.fetchNoteSummary(id: selected.id), NoteSummary(current))
        let noPlans = try fetchSnapshot([], overlays: [selected.id: overlay(for: selected.id)])
        XCTAssertEqual(noPlans.persistedSummaries, persistedBeforeOverlay)
        XCTAssertEqual(
            try XCTUnwrap(noPlans.summaries.first { $0.id == selected.id }).title,
            draft.title
        )
        XCTAssertTrue(noPlans.matchingIndicesByFolder.isEmpty)
    }

    func testDocumentOnlyOverlayKeepsStoredMetadataAndUsesDraftBodyFacts() throws {
        let note = try notes.createNote(document: .fromPlainText("Stored owner\nstored needle"))
        let current = try XCTUnwrap(notes.fetchNote(id: note.id))
        var draft = current
        draft.title = "Draft-only title"
        draft.tags = ["draft/tag"]
        draft.isPinned = true
        draft.isDeleted = true
        draft.updatedAt = referenceDate
        let overlay = SmartFolderDraftOverlay(
            input: SmartFolderRuleInput(
                summary: NoteSummary(draft), plainText: "live needle",
                checklist: .init(hasAny: true, hasUnchecked: true),
                hasAudioSegment: true, attachmentKinds: [.pdf]
            ),
            replacesMetadata: false
        )
        let storedText = SmartFolder(name: "Stored text", rules: [.textContains("stored needle")])
        let liveText = SmartFolder(name: "Not yet published text", rules: [.textContains("live needle")])
        let checklist = SmartFolder(name: "Live checklist", rules: [.checklist(.hasUnchecked)])
        let audio = SmartFolder(name: "Live audio", rules: [.hasAttachments(.audio)])
        let pdf = SmartFolder(name: "Captured attachments", rules: [.hasAttachments(.pdf)])
        let snapshot = try fetchSnapshot(
            [storedText, liveText, checklist, audio, pdf], overlays: [note.id: overlay]
        )
        XCTAssertEqual(snapshot.summaries, [NoteSummary(current)])
        XCTAssertEqual(snapshot.persistedSummaries, [NoteSummary(current)])
        for folder in [storedText, checklist, audio, pdf] {
            XCTAssertEqual(try matchedSummaries(snapshot, folder: folder).map(\.id), [note.id])
        }
        XCTAssertTrue(try matchedSummaries(snapshot, folder: liveText).isEmpty)
    }

    func testMissingOverlayFactsAndIdentityMismatchAreExplicitErrors() throws {
        var document = checklistDocument("Input owner", checked: false, task: "stored needle")
        document.segments.append(.audio(id: UUID(), attachmentId: UUID(), duration: 1, transcript: nil))
        let note = try notes.createNote(document: document)
        _ = try saveAttachment(owner: note.id, kind: .pdf)
        let current = try XCTUnwrap(notes.fetchNote(id: note.id))
        let summary = NoteSummary(current)
        let cases: [(SmartFolderRule, SmartFolderRuleInput, Bool, SmartFolderInputRequirements)] = [
            (.textContains("stored needle"), .init(summary: summary), true, .plainText),
            (.checklist(.hasUnchecked), .init(summary: summary), false, .checklist),
            (
                .hasAttachments(.audio), .init(summary: summary, attachmentKinds: []),
                false, .audioSegment
            ),
            (.hasAttachments(.pdf), .init(summary: summary), false, .attachmentKinds)
        ]
        for (rule, input, replacesMetadata, required) in cases {
            let folder = SmartFolder(name: "Missing input", rules: [rule])
            XCTAssertThrowsError(try fetchSnapshot(
                [folder],
                overlays: [note.id: .init(input: input, replacesMetadata: replacesMetadata)]
            )) { error in
                XCTAssertEqual(
                    error as? SmartFolderMaterializationError,
                    SmartFolderMaterializationError.unresolvedOverlay(noteID: note.id, requirements: required)
                )
            }
        }

        var wrongIdentity = current
        wrongIdentity.id = UUID()
        XCTAssertThrowsError(try fetchSnapshot(
            [SmartFolder(name: "Identity", rules: [.isLocked(false)])],
            overlays: [
                note.id: .init(input: .init(summary: NoteSummary(wrongIdentity)), replacesMetadata: false)
            ]
        )) { error in
            XCTAssertEqual(
                error as? SmartFolderMaterializationError,
                SmartFolderMaterializationError.overlayIdentityMismatch(
                    key: note.id, inputID: wrongIdentity.id
                )
            )
        }
    }

    func testAbsentAndDeletedOverlaysDoNotAddRowsOrRequireFacts() throws {
        let active = try notes.createNote(title: "Active owner")
        let deleted = try notes.createNote(title: "Deleted owner")
        try database.inTransaction { conn in
            try conn.run("UPDATE notes SET is_deleted = 1 WHERE id = ?;", params: [.uuid(deleted.id)])
        }
        let deletedState = try XCTUnwrap(notes.fetchNote(id: deleted.id))
        let absent = Note(id: UUID(), folderId: active.folderId, title: "Absent draft")
        let folder = SmartFolder(name: "Requires body", rules: [.checklist(.hasUnchecked)])
        let snapshot = try fetchSnapshot(
            [folder],
            overlays: [
                deleted.id: .init(input: .init(summary: NoteSummary(deletedState)), replacesMetadata: true),
                absent.id: .init(input: .init(summary: NoteSummary(absent)), replacesMetadata: true)
            ]
        )
        XCTAssertEqual(snapshot.summaries.map(\.id), [active.id])
        XCTAssertTrue(try matchedSummaries(snapshot, folder: folder).isEmpty)
    }

    func testDecisiveRulesDoNotRequireUnusedOverlayFacts() throws {
        let note = try notes.createNote(title: "Title answer")
        try database.inTransaction { conn in
            try conn.run(
                "UPDATE notes SET is_pinned = 1, is_quick_note = 1 WHERE id = ?;", params: [.uuid(note.id)]
            )
        }
        let summary = try XCTUnwrap(notes.fetchNoteSummary(id: note.id))
        let incomplete = SmartFolderDraftOverlay(
            input: .init(summary: summary), replacesMetadata: true
        )
        let any = SmartFolder(
            name: "Any short circuit", matchMode: .any,
            rules: [.textContains("missing body text"), .isPinned(true)]
        )
        let all = SmartFolder(
            name: "All short circuit", rules: [.checklist(.hasUnchecked), .isPinned(false)]
        )
        let title = SmartFolder(name: "Title short circuit", rules: [.textContains("Title answer")])
        let quick = SmartFolder(
            name: "Audio short circuit", matchMode: .any,
            rules: [.hasAttachments(.audio), .isQuickNote(true)]
        )
        let snapshot = try fetchSnapshot([any, all, title, quick], overlays: [note.id: incomplete])
        for folder in [any, title, quick] {
            XCTAssertEqual(try matchedSummaries(snapshot, folder: folder).map(\.id), [note.id])
        }
        XCTAssertTrue(try matchedSummaries(snapshot, folder: all).isEmpty)

        let audio = SmartFolder(name: "Attachment decides audio", rules: [.hasAttachments(.audio)])
        let knownAudio = SmartFolderDraftOverlay(
            input: .init(summary: summary, attachmentKinds: [.audio]), replacesMetadata: true
        )
        let audioSnapshot = try fetchSnapshot([audio], overlays: [note.id: knownAudio])
        XCTAssertEqual(try matchedSummaries(audioSnapshot, folder: audio).map(\.id), [note.id])
        let noPlans = try fetchSnapshot([], overlays: [note.id: incomplete])
        XCTAssertEqual(noPlans.summaries, [summary])
        XCTAssertTrue(noPlans.matchingIndicesByFolder.isEmpty)
    }

    func testAbsentAndCorruptStoredBodiesHaveEmptyBodyFactsAndStoredPlaintext() throws {
        let fixtures = try ["Corrupt", "Absent", "Empty blob"].map {
            try notes.createNote(document: checklistDocument($0, checked: false))
        }
        let payloads: [SQLiteValue] = [.blob(Data("not-json".utf8)), .null, .blob(Data())]
        try database.inTransaction { conn in
            for index in fixtures.indices {
                try conn.run(
                    """
                    UPDATE notes SET document_json = ?, plain_text = 'persisted needle', updated_at = ?,
                        has_checklist = 0, has_attachments = 0, has_sketches = 0 WHERE id = ?;
                    """,
                    params: [
                        payloads[index], .date(referenceDate.addingTimeInterval(-Double(index))),
                        .uuid(fixtures[index].id)
                    ]
                )
            }
        }
        let folders = [
            SmartFolder(name: "Any checklist", rules: [.checklist(.any)]),
            SmartFolder(name: "Unchecked", rules: [.checklist(.hasUnchecked)]),
            SmartFolder(name: "All checked", rules: [.checklist(.allChecked)]),
            SmartFolder(name: "Audio", rules: [.hasAttachments(.audio)]),
            SmartFolder(name: "Stored text", rules: [.textContains("persisted needle")])
        ]
        let snapshot = try assertLoadedParity(folders)
        for folder in folders.dropLast() {
            XCTAssertTrue(try matchedSummaries(snapshot, folder: folder).isEmpty)
        }
        XCTAssertEqual(try matchedSummaries(snapshot, folder: try XCTUnwrap(folders.last)).count, fixtures.count)
    }

    private func checklistDocument(
        _ title: String, checked: Bool, task: String = "Task"
    ) -> NoteDocument {
        NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: title)]),
                RichParagraph(style: .checklist, runs: [TextRun(text: task)], isChecked: checked)
            ])
        ])
    }

    @discardableResult
    private func saveAttachment(owner: UUID, kind: AttachmentKind) throws -> Attachment {
        let attachment = Attachment(
            noteId: owner, kind: kind, filename: "fixture.bin", mimeType: "application/octet-stream",
            byteSize: 1, relativePath: "\(owner.uuidString)/fixture.bin",
            createdAt: referenceDate
        )
        try notes.saveAttachment(attachment)
        return attachment
    }

    private func fetchSnapshot(
        _ folders: [SmartFolder], overlays: [UUID: SmartFolderDraftOverlay] = [:]
    ) throws -> SmartFolderCatalogSnapshot {
        try notes.fetchSmartFolderSnapshot(
            plans: Dictionary(uniqueKeysWithValues: folders.map {
                ($0.id, SmartFolderEvaluationPlan(smartFolder: $0, referenceDate: referenceDate))
            }),
            overlays: overlays
        )
    }

    private func matchedSummaries(
        _ snapshot: SmartFolderCatalogSnapshot, folder: SmartFolder
    ) throws -> [NoteSummary] {
        let indices = try XCTUnwrap(snapshot.matchingIndicesByFolder[folder.id])
        return indices.map { snapshot.summaries[$0] }
    }

    @discardableResult
    private func assertLoadedParity(_ folders: [SmartFolder]) throws -> SmartFolderCatalogSnapshot {
        let loaded = try notes.fetchAllNotes()
        let attachments = try notes.fetchAllAttachments()
        let snapshot = try fetchSnapshot(folders)
        XCTAssertEqual(snapshot.summaries, loaded.map { NoteSummary($0) })
        XCTAssertEqual(snapshot.persistedSummaries, loaded.map { NoteSummary($0) })
        for folder in folders {
            let expected = SmartFolderEvaluator.evaluate(
                folder, notes: loaded, attachments: attachments, referenceDate: referenceDate
            )
            XCTAssertEqual(
                try matchedSummaries(snapshot, folder: folder),
                expected.map { NoteSummary($0) },
                folder.name
            )
        }
        return snapshot
    }
}
