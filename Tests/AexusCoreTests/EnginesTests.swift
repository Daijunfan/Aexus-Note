import XCTest
@testable import AexusCore

final class EnginesTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var repo: NoteRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusEnginesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("engines.sqlite"))
        store = AttachmentStore(baseURL: tempDir)
        repo = NoteRepository(database: db, attachmentStore: store)
    }

    override func tearDownWithError() throws {
        repo = nil
        db = nil
        store = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testLinkAndTagParserHandlesNestedUnicodeAndIgnoresHexAndURLs() {
        let sample = """
        # Markdown Heading Should Not Be Tag
        ## Another Heading
        Colors #FFF and #E5A900 and #1a2b3c are hex, not tags.
        URL https://example.com/docs/#section-one should be ignored.
        Valid tags: #work/swift #中文标签 #notes-app #project_2026
        Links: [[Architecture Overview]] and >>Monthly Budget.
        """

        let tags = LinkAndTagParser.extractTags(from: sample)
        XCTAssertEqual(tags, ["work/swift", "中文标签", "notes-app", "project_2026"])

        let refs = LinkAndTagParser.extractNoteReferences(from: sample)
        XCTAssertEqual(refs.map(\.targetTitle), ["Architecture Overview", "Monthly Budget"])
    }

    func testBacklinksResolutionAcrossNotes() throws {
        let target = try repo.createNote(document: .fromPlainText("Architecture Overview\nCore design"))
        let sourceA = try repo.createNote(document: .fromPlainText("Design Review\nSee [[Architecture Overview]] for details"))
        let sourceB = try repo.createNote(document: .fromPlainText("Sprint Notes\nFollow >>Architecture Overview"))

        let backlinks = try repo.fetchBacklinks(for: target.id)
        XCTAssertEqual(Set(backlinks.map(\.sourceNoteId)), Set([sourceA.id, sourceB.id]))

        let outgoingA = try repo.fetchOutgoingLinks(for: sourceA.id)
        XCTAssertEqual(outgoingA.map(\.targetNoteId), [target.id])
    }

    func testSearchHydratesFreshDocumentsAfterExternalCommits() throws {
        let original = try repo.createNote(
            document: .fromPlainText("Shared Note\nBeforeSyncTokenOnly")
        )
        let engine = SearchEngine(repository: repo, database: db)

        XCTAssertEqual(
            try engine.search(query: "BeforeSyncTokenOnly").map(\.id),
            [original.id]
        )

        let externalDatabase = try DatabaseManager(databaseURL: db.databaseURL)
        let externalRepository = NoteRepository(
            database: externalDatabase,
            attachmentStore: store
        )
        var edited = try XCTUnwrap(
            try externalRepository.fetchNote(id: original.id)
        )
        edited.document = .fromPlainText("Shared Note\nAfterSyncTokenOnly")
        let saved = try externalRepository.saveNote(edited)

        XCTAssertTrue(try engine.search(query: "BeforeSyncTokenOnly").isEmpty)
        let refreshed = try engine.search(query: "AfterSyncTokenOnly")
        XCTAssertEqual(refreshed.map(\.id), [original.id])
        let refreshedNote = try XCTUnwrap(refreshed.first?.note)
        XCTAssertEqual(refreshedNote.document, saved.document)
        XCTAssertEqual(refreshedNote.plainText, saved.plainText)

        try externalRepository.softDeleteNote(id: original.id)
        XCTAssertTrue(try engine.search(query: "AfterSyncTokenOnly").isEmpty)

        try externalRepository.restoreNote(id: original.id)
        let restored = try engine.search(query: "AfterSyncTokenOnly")
        XCTAssertEqual(restored.map(\.id), [original.id])
        let restoredNote = try XCTUnwrap(restored.first?.note)
        XCTAssertEqual(restoredNote.document, saved.document)
        XCTAssertEqual(restoredNote.plainText, saved.plainText)
    }

    func testSmartFolderEvaluatorAllRules() throws {
        let folderA = try repo.createFolder(name: "Projects")
        let folderB = try repo.createFolder(name: "Archive")
        let now = Date()

        let note1 = Note(
            folderId: folderA.id,
            title: "Swift Roadmap",
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Swift Roadmap")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Open task")], isChecked: false)
                ])
            ]),
            plainText: "Swift Roadmap\nOpen task #work/swift",
            isPinned: true,
            isLocked: false,
            isQuickNote: true,
            createdAt: now.addingTimeInterval(-2 * 86_400),
            updatedAt: now.addingTimeInterval(-1 * 86_400),
            tags: ["work/swift"],
            hasChecklist: true,
            hasAttachments: true,
            hasLinks: true
        )

        let note2 = Note(
            folderId: folderB.id,
            title: "Old Completed",
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Old Completed")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Done task")], isChecked: true)
                ])
            ]),
            plainText: "Old Completed\nDone task #personal",
            isPinned: false,
            isLocked: true,
            isQuickNote: false,
            createdAt: now.addingTimeInterval(-30 * 86_400),
            updatedAt: now.addingTimeInterval(-20 * 86_400),
            tags: ["personal"],
            hasChecklist: true,
            hasAttachments: false,
            hasLinks: false
        )

        let note3 = Note(
            folderId: folderB.id,
            title: "Unlocked Completed",
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Unlocked Completed")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Finished task")], isChecked: true)
                ])
            ]),
            plainText: "Unlocked Completed\nFinished task #done",
            isPinned: false,
            isLocked: false,
            isQuickNote: false,
            createdAt: now.addingTimeInterval(-30 * 86_400),
            updatedAt: now.addingTimeInterval(-20 * 86_400),
            tags: ["done"],
            hasChecklist: true,
            hasAttachments: false,
            hasLinks: false
        )

        let att = Attachment(noteId: note1.id, kind: .pdf, filename: "spec.pdf", mimeType: "application/pdf", byteSize: 100, relativePath: "x")
        let notes = [note1, note2, note3]

        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "NestedTag", rules: [.tag("work")]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        // Locked notes must never match non-`.isLocked` rules (even if stale fields exist in memory).
        XCTAssertTrue(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "LockedTagBlocked", rules: [.tag("personal")]), notes: notes, attachments: [att], referenceDate: now).isEmpty
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "RecentCreated", rules: [.createdWithinDays(5)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "RecentEdited", rules: [.editedWithinDays(5)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "Unchecked", rules: [.checklist(.hasUnchecked)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "AllChecked", rules: [.checklist(.allChecked)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note3.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "PDFs", rules: [.hasAttachments(.pdf)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "FolderA", rules: [.inFolder(folderA.id)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "PinnedQuick", matchMode: .all, rules: [.isPinned(true), .isQuickNote(true), .hasLinks(true)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "Locked", rules: [.isLocked(true)]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note2.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "Text", rules: [.textContains("Roadmap")]), notes: notes, attachments: [att], referenceDate: now).map(\.id),
            [note1.id]
        )
        XCTAssertEqual(
            SmartFolderEvaluator.evaluate(SmartFolder(name: "Any", matchMode: .any, rules: [.isPinned(true), .isLocked(true)]), notes: notes, attachments: [att], referenceDate: now).count,
            2
        )
    }

    func testSearchEnginePrefixAndFilterChipsAndOCR() throws {
        let n1 = try repo.createNote(
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Architecture Blueprint")]),
                    RichParagraph(style: .body, runs: [TextRun(text: "Knowledge graph indexing #engineering")])
                ]),
                .table(id: UUID(), data: TableData(rows: [["Key", "Val"], ["DB", "SQLite"]]))
            ]),
            isPinned: true
        )
        let n2 = try repo.createNote(document: .fromPlainText("Grocery List\nBuy milk and apples"))
        let att = try store.saveData(Data("dummy".utf8), noteId: n2.id, filename: "receipt.png")
        try repo.saveAttachment(att)
        try repo.updateAttachmentOCR(id: att.id, ocrText: "SupermarketTotal ReceiptScan")

        let engine = SearchEngine(repository: repo, database: db)
        // Prefix search matches "Blueprint" via "Blue*"
        let prefixResults = try engine.search(query: "Blue")
        XCTAssertEqual(prefixResults.map(\.id), [n1.id])

        // Filter chip combination
        let tablePinned = try engine.search(query: "", filters: [.tables, .pinned, .tag("engineering")])
        XCTAssertEqual(tablePinned.map(\.id), [n1.id])

        // OCR text indexed into FTS5
        let ocrResults = try engine.search(query: "ReceiptScan")
        XCTAssertEqual(ocrResults.map(\.id), [n2.id])

        // Punctuation and FTS5 reserved keywords must never cause SQLite FTS5 syntax errors.
        _ = try repo.createNote(document: .fromPlainText("Work Guide\nUsing #work/swift and notes-app OR NOT"))
        XCTAssertEqual(try engine.search(query: "work/swift").count, 1)
        XCTAssertEqual(try engine.search(query: "notes-app").count, 1)
        XCTAssertEqual(try engine.search(query: "NOT").count, 1)
    }
}
