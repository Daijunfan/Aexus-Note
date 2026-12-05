import XCTest
@testable import AexusCore

final class DatabaseAndRepositoryTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var repo: NoteRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dbURL = tempDir.appendingPathComponent("test.sqlite")
        db = try DatabaseManager(databaseURL: dbURL)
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

    func testWALModeAndSchemaInitialization() throws {
        let mode = try db.currentJournalMode()
        XCTAssertEqual(mode.lowercased(), "wal")
    }

    func testFolderHierarchyAndCyclePrevention() throws {
        let root = try repo.createFolder(name: "Engineering")
        let child = try repo.createFolder(name: "macOS", parentId: root.id)
        let grandchild = try repo.createFolder(name: "SwiftUI", parentId: child.id)

        XCTAssertThrowsError(try repo.moveFolder(id: root.id, newParentId: root.id)) { error in
            guard case RepositoryError.folderCycleDetected = error else {
                XCTFail("Expected folderCycleDetected, got \(error)")
                return
            }
        }
        XCTAssertThrowsError(try repo.moveFolder(id: root.id, newParentId: grandchild.id)) { error in
            guard case RepositoryError.folderCycleDetected = error else {
                XCTFail("Expected folderCycleDetected, got \(error)")
                return
            }
        }

        // Moving grandchild directly under root is valid.
        try repo.moveFolder(id: grandchild.id, newParentId: root.id)
        let reloaded = try repo.fetchFolder(id: grandchild.id)
        XCTAssertEqual(reloaded?.parentId, root.id)
    }

    func testDefaultNotesFolderCannotBeDeletedAndFolderDeleteTrashesNotes() throws {
        let defaultFolder = try repo.defaultNotesFolder()
        XCTAssertThrowsError(try repo.deleteFolder(id: defaultFolder.id))

        let work = try repo.createFolder(name: "TempWork")
        let note = try repo.createNote(inFolder: work.id, title: "Folder Note")
        try repo.deleteFolder(id: work.id)

        XCTAssertNil(try repo.fetchFolder(id: work.id))
        let trashed = try repo.fetchNote(id: note.id)
        XCTAssertEqual(trashed?.isDeleted, true)
    }

    func testNoteCRUDPinDuplicateMoveSoftDeleteRestoreAndPurge() throws {
        let folderA = try repo.createFolder(name: "A")
        let folderB = try repo.createFolder(name: "B")

        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Release Checklist")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Verify WAL mode")], isChecked: false),
                RichParagraph(style: .body, runs: [TextRun(text: "Ship build #release")])
            ])
        ])
        let note = try repo.createNote(inFolder: folderA.id, document: doc)
        XCTAssertEqual(note.title, "Release Checklist")
        XCTAssertTrue(note.hasChecklist)
        XCTAssertEqual(note.tags, ["release"])
        XCTAssertGreaterThan(note.wordCount, 2)

        // Pin & Duplicate & Move
        let pinned = try repo.togglePin(id: note.id)
        XCTAssertTrue(pinned.isPinned)

        let dup = try repo.duplicateNote(id: note.id)
        XCTAssertNotEqual(dup.id, note.id)
        XCTAssertTrue(dup.title.contains("Copy"))
        XCTAssertFalse(dup.isPinned)

        try repo.moveNote(id: dup.id, toFolder: folderB.id)
        XCTAssertEqual(try repo.fetchNote(id: dup.id)?.folderId, folderB.id)

        // Soft delete & restore
        try repo.softDeleteNote(id: note.id)
        XCTAssertEqual(try repo.fetchRecentlyDeletedNotes().map(\.id), [note.id])
        try repo.restoreNote(id: note.id)
        XCTAssertEqual(try repo.fetchNote(id: note.id)?.isDeleted, false)

        // Purge >30 days
        try repo.softDeleteNote(id: dup.id)
        let oldDate = Date().addingTimeInterval(-35 * 86_400)
        try db.perform { conn in
            try conn.run("UPDATE notes SET deleted_at = ? WHERE id = ?;", params: [.date(oldDate), .uuid(dup.id)])
        }
        let purged = try repo.purgeDeletedNotes(olderThanDays: 30)
        XCTAssertEqual(purged, 1)
        XCTAssertNil(try repo.fetchNote(id: dup.id))
    }

    func testCatalogTagCountsPreserveDatabaseSpellingAndVisibility() throws {
        let first = try repo.createNote(document: .fromPlainText("First"))
        let second = try repo.createNote(document: .fromPlainText("Second"))
        let locked = try repo.createNote(document: .fromPlainText("Locked"))
        let deleted = try repo.createNote(document: .fromPlainText("Deleted"))
        try db.perform { connection in
            for (id, tags) in [(first.id, ["Swift", "Swift"]), (second.id, ["swift", "日本語"]),
                               (locked.id, ["private"]), (deleted.id, ["trash"])] {
                let json = try JSONEncoder().encode(tags)
                try connection.run("UPDATE notes SET tags_json = ? WHERE id = ?;",
                                   params: [.text(String(decoding: json, as: UTF8.self)), .uuid(id)])
            }
            try connection.run("UPDATE notes SET is_locked = 1 WHERE id = ?;", params: [.uuid(locked.id)])
            try connection.run("UPDATE notes SET is_deleted = 1 WHERE id = ?;", params: [.uuid(deleted.id)])
        }
        let summaries = try repo.fetchNoteSummaries(includeDeleted: true)
        let expected = try repo.fetchAllTags()
        let actual = try repo.tagCounts(forActiveSummaries: Array(summaries.reversed()))
        XCTAssertEqual(actual.map(\.tag), expected.map(\.tag))
        XCTAssertEqual(actual.map(\.count), expected.map(\.count))
        XCTAssertEqual(actual.first { $0.tag.lowercased() == "swift" }?.count, 3)
        XCTAssertEqual(actual.count, 2)
    }

    func testTagRenameAndDeleteAcrossNotes() throws {
        let f = try repo.defaultNotesFolder()
        let n1 = try repo.createNote(inFolder: f.id, document: .fromPlainText("Alpha\nWorking on #oldtag today"))
        let n2 = try repo.createNote(inFolder: f.id, document: .fromPlainText("Beta\nAlso #OLDTAG and #keep"))

        let renamedCount = try repo.renameTag(from: "oldtag", to: "newtag")
        XCTAssertEqual(renamedCount, 2)

        let tags = try repo.fetchAllTags()
        XCTAssertTrue(tags.contains(where: { $0.tag == "newtag" && $0.count == 2 }))
        XCTAssertFalse(tags.contains(where: { $0.tag.lowercased() == "oldtag" }))

        let deletedCount = try repo.deleteTag("newtag")
        XCTAssertEqual(deletedCount, 2)
        XCTAssertEqual(try repo.fetchNote(id: n1.id)?.tags, [])
        XCTAssertEqual(try repo.fetchNote(id: n2.id)?.tags, ["keep"])
    }

    func testVersionSnapshotAndRestore() throws {
        let note = try repo.createNote(document: .fromPlainText("Draft 1\nOriginal body"))
        let v1 = try repo.createVersionSnapshot(for: note.id, reason: "V1")

        var edited = note
        edited.document = .fromPlainText("Draft 2\nModified body")
        _ = try repo.saveNote(edited)
        XCTAssertEqual(try repo.fetchNote(id: note.id)?.title, "Draft 2")

        let restored = try repo.restoreVersion(v1)
        XCTAssertEqual(restored.title, "Draft 1")
        let versions = try repo.fetchVersions(for: note.id)
        XCTAssertEqual(versions.count, 2) // V1 + automatic Before Restore snapshot
    }

    func testBuiltInTemplatesAndSettings() throws {
        let templates = try repo.fetchAllTemplates()
        XCTAssertGreaterThanOrEqual(templates.count, 6)
        let names = Set(templates.map(\.name))
        XCTAssertTrue(names.contains("Meeting Notes"))
        XCTAssertTrue(names.contains("Daily Journal"))
        XCTAssertTrue(names.contains("Project Brief"))
        XCTAssertTrue(names.contains("Cornell Notes"))
        XCTAssertTrue(names.contains("Bug Report"))
        XCTAssertTrue(names.contains("Weekly Review"))

        var settings = try repo.loadSettings()
        settings.appearance = .dark
        settings.defaultFontSize = 18
        settings.zoomScale = 1.4
        settings.enableMathNotes = false
        try repo.saveSettings(settings)

        let reloaded = try repo.loadSettings()
        XCTAssertEqual(reloaded, settings)
        XCTAssertEqual(reloaded.zoomScale, 1.4, accuracy: 1e-6)
        XCTAssertEqual(reloaded.zoomPercentage, 140)

        // Simulate full app quit & relaunch with a fresh DatabaseManager + NoteRepository on the same SQLite file
        let reopenedDB = try DatabaseManager(databaseURL: db.databaseURL)
        let reopenedRepo = NoteRepository(database: reopenedDB, attachmentStore: store)
        let afterRelaunch = try reopenedRepo.loadSettings()
        XCTAssertEqual(afterRelaunch.zoomScale, 1.4, accuracy: 1e-6)
        XCTAssertEqual(afterRelaunch.zoomPercentage, 140)
    }

    func testAttachmentStoreAndBackupRoundTrip() throws {
        let note = try repo.createNote(document: .fromPlainText("With Image\n#media"))
        let payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let attachment = try store.saveData(payload, noteId: note.id, filename: "sample.png")
        try repo.saveAttachment(attachment)
        XCTAssertEqual(try store.readData(for: attachment), payload)
        XCTAssertEqual(try store.totalStorageBytes(), Int64(payload.count))

        let backupDir = tempDir.appendingPathComponent("BackupOut", isDirectory: true)
        let backupURL = try BackupManager().exportBackup(from: repo, to: backupDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.appendingPathComponent("manifest.json").path))

        // Restore into a completely fresh repository
        let restoreDir = tempDir.appendingPathComponent("RestoreTarget", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreDir, withIntermediateDirectories: true)
        let restoreDB = try DatabaseManager(databaseURL: restoreDir.appendingPathComponent("restored.sqlite"))
        let restoreStore = AttachmentStore(baseURL: restoreDir)
        let restoreRepo = NoteRepository(database: restoreDB, attachmentStore: restoreStore)

        try BackupManager().restoreBackup(from: backupURL, into: restoreRepo)
        let restoredNote = try restoreRepo.fetchNote(id: note.id)
        XCTAssertEqual(restoredNote?.title, "With Image")
        let restoredAttachments = try restoreRepo.fetchAttachments(for: note.id)
        XCTAssertEqual(restoredAttachments.count, 1)
        XCTAssertEqual(try restoreStore.readData(for: restoredAttachments[0]), payload)
    }

    func testSampleDataSeederIsIdempotent() throws {
        let seededFirst = try SampleDataSeeder.seedIfNeeded(repository: repo)
        XCTAssertTrue(seededFirst)
        let notesFirst = try repo.fetchAllNotes()
        XCTAssertEqual(notesFirst.count, 5)
        XCTAssertEqual(try repo.fetchAllSmartFolders().count, 2)

        let seededSecond = try SampleDataSeeder.seedIfNeeded(repository: repo)
        XCTAssertFalse(seededSecond)
        XCTAssertEqual(try repo.fetchAllNotes().count, 5)
    }

    func testBlockPageCreateInheritsParentFolderId() throws {
        let blockRepo = BlockPageRepository(database: db)
        let folder = try repo.createFolder(name: "Project Pages")
        let root = try blockRepo.createPage(title: "Root Page", folderId: folder.id)
        let child = try blockRepo.createPage(title: "Child Page", parentPageId: root.id, folderId: nil)

        XCTAssertEqual(child.folderId, folder.id)
        let persistedChild = try blockRepo.fetchPage(id: child.id)
        XCTAssertEqual(persistedChild?.folderId, folder.id)
    }

    func testDeleteFolderRecursivelyTrashesMixedChildBlockPagesAndNotes() throws {
        let blockRepo = BlockPageRepository(database: db)
        let defaultFolder = try repo.defaultNotesFolder()

        let outsideNote = try repo.createNote(inFolder: defaultFolder.id, title: "Outside Top-Level Note")
        let outsidePage = try blockRepo.createPage(title: "Outside Top-Level Page", folderId: nil)

        let folder = try repo.createFolder(name: "Ephemeral Mixed Folder")
        let folderNote = try repo.createNote(inFolder: folder.id, title: "Folder Note")
        let pageUnderNote = try blockRepo.createPage(
            title: "Page Under Note",
            folderId: nil,
            placement: .page(PageTreeReference(kind: .notes, id: folderNote.id))
        )
        // Ensure recursive deletion still catches nested block pages even when their own folder_id is NULL.
        try db.perform { conn in
            try conn.run("UPDATE block_pages SET folder_id = NULL WHERE id = ?;", params: [.uuid(pageUnderNote.id)])
        }

        let rootPage = try blockRepo.createPage(title: "Folder Root Page", folderId: folder.id)
        let nestedChildPage = try blockRepo.createPage(title: "Nested Child Page", parentPageId: rootPage.id)
        let noteUnderPage = try repo.createNote(
            title: "Note Under Page",
            placement: .page(PageTreeReference(kind: .notion, id: rootPage.id))
        )

        try repo.deleteFolder(id: folder.id)

        XCTAssertNil(try repo.fetchFolder(id: folder.id))
        XCTAssertEqual(try repo.fetchNote(id: folderNote.id)?.isDeleted, true)
        XCTAssertEqual(try repo.fetchNote(id: noteUnderPage.id)?.isDeleted, true)
        XCTAssertEqual(try blockRepo.fetchPage(id: pageUnderNote.id)?.isDeleted, true)
        XCTAssertEqual(try blockRepo.fetchPage(id: rootPage.id)?.isDeleted, true)
        XCTAssertEqual(try blockRepo.fetchPage(id: nestedChildPage.id)?.isDeleted, true)

        XCTAssertEqual(try repo.fetchNote(id: outsideNote.id)?.isDeleted, false)
        XCTAssertEqual(try blockRepo.fetchPage(id: outsidePage.id)?.isDeleted, false)
    }
}
