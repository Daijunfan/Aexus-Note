import XCTest
@testable import AexusCore

final class ManagerFullV6BackupAndCrossSpaceTests: XCTestCase {
    func testFullV6BackupAndRestorePreservesAllThreeNewStudiosAndCrossLinks() throws {
        let fm = FileManager.default
        let srcDir = fm.temporaryDirectory.appendingPathComponent("aexus-v6-backup-src-\(UUID().uuidString)", isDirectory: true)
        let dstDir = fm.temporaryDirectory.appendingPathComponent("aexus-v6-backup-dst-\(UUID().uuidString)", isDirectory: true)
        let backupRoot = fm.temporaryDirectory.appendingPathComponent("aexus-v6-archive-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: srcDir)
            try? fm.removeItem(at: dstDir)
            try? fm.removeItem(at: backupRoot)
        }
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)

        // 1. Populate source DB with Notes, Study (Doc + Excerpt Tree + Ink + Flashcard), BlockPage + Inline DB + AdvancedConfig, MindMap, and CrossLinks
        let srcDB = try DatabaseManager(databaseURL: srcDir.appendingPathComponent("notes.sqlite"))
        let srcStore = AttachmentStore(baseURL: srcDir)
        let srcNoteRepo = NoteRepository(database: srcDB, attachmentStore: srcStore)
        let folder = try srcNoteRepo.defaultNotesFolder()
        let note = try srcNoteRepo.createNote(inFolder: folder.id, title: "Quantum Computing Notes")

        // Create StudyLibrary file on disk
        let studyLibDir = srcDir.appendingPathComponent("StudyLibrary/Documents", isDirectory: true)
        try fm.createDirectory(at: studyLibDir, withIntermediateDirectories: true)
        try Data("# Sample Paper".utf8).write(to: studyLibDir.appendingPathComponent("paper.md"))

        let studyRepo = StudyRepository(database: srcDB)
        let studyDoc = try studyRepo.createDocument(
            title: "Attention Is All You Need",
            filePath: "Documents/paper.md",
            format: .markdown,
            pageCount: 12,
            folderId: folder.id,
            linkedNoteId: note.id
        )
        let parentExcerpt = try studyRepo.createExcerpt(
            StudyExcerpt(
                documentId: studyDoc.id,
                kind: .text,
                pageIndex: 2,
                quoteText: "Scaled Dot-Product Attention",
                cardTitle: "Core Mechanism",
                colorHex: "#FFD60A",
                linkedNoteId: note.id
            )
        )
        let childExcerpt = try studyRepo.createExcerpt(
            StudyExcerpt(
                documentId: studyDoc.id,
                parentId: parentExcerpt.id,
                kind: .rectSnapshot,
                pageIndex: 3,
                rect: StudyNormalizedRect(x: 0.1, y: 0.2, width: 0.6, height: 0.3),
                quoteText: "Multi-Head Diagram",
                cardTitle: "Architecture Figure"
            )
        )
        _ = try studyRepo.saveInkStroke(
            StudyInkStroke(
                documentId: studyDoc.id,
                pageIndex: 2,
                tool: .highlighter,
                colorHex: "#FFD60A",
                lineWidth: 12,
                opacity: 0.35,
                points: [
                    StudyInkPoint(x: 0.1, y: 0.2, pressure: 0.6, timestamp: 0),
                    StudyInkPoint(x: 0.5, y: 0.2, pressure: 0.8, timestamp: 0.1)
                ]
            )
        )
        let flashcard = try studyRepo.saveFlashcard(
            StudyFlashcard(
                documentId: studyDoc.id,
                excerptId: parentExcerpt.id,
                front: "What scales dot-product attention?",
                back: "1 / sqrt(d_k)",
                deckName: "Transformers",
                state: .review,
                stability: 8.5,
                difficulty: 4.2,
                reps: 3
            )
        )
        let standaloneCard = try studyRepo.saveFlashcard(
            StudyFlashcard(
                documentId: nil,
                excerptId: nil,
                front: "Standalone Concept",
                back: "Preserved even without documentId",
                deckName: "General"
            )
        )

        // BlockPage hierarchy + WorkspaceDatabase with AdvancedConfig & parentPageId
        let pageRepo = BlockPageRepository(database: srcDB)
        let rootPage = try pageRepo.createPage(
            title: "Research Hub",
            icon: "sparkles",
            folderId: folder.id,
            isFavorite: true,
            isFullWidth: true,
            blocks: [.heading1("Overview"), .columnList(columnCount: 2)],
            linkedNoteId: note.id
        )
        let subPage = try pageRepo.createPage(
            title: "Experiment Log",
            parentPageId: rootPage.id,
            blocks: [.todo("Run FSRS benchmark", isChecked: true)]
        )

        let wsRepo = WorkspaceRepository(database: srcDB)
        let inlineDB = WorkspaceDatabase(title: "Experiments DB", defaultViewType: .table)
        try wsRepo.saveDatabase(inlineDB)
        try wsRepo.setParentPageId(rootPage.id, forDatabase: inlineDB.id)
        var advCfg = DatabaseAdvancedConfig()
        advCfg.formulas = [FormulaPropertySpec(name: "Score2x", expression: "2 * 21")]
        try wsRepo.saveAdvancedConfig(advCfg, forDatabase: inlineDB.id)

        // MindMap workbook
        let mmRepo = MindMapRepository(database: srcDB)
        let mmDoc = try mmRepo.createDocument(
            title: "System Architecture MindMap",
            folderId: folder.id,
            structure: .logicChart,
            linkedStudyDocId: studyDoc.id,
            linkedNoteId: note.id,
            isFavorite: true
        )

        // CrossLink
        let clRepo = CrossLinkRepository(database: srcDB)
        _ = try clRepo.link(
            sourceKind: .note,
            sourceId: note.id,
            targetKind: .mindMap,
            targetId: mmDoc.id,
            relation: .compiledTo
        )

        // 2. Export .aexusbackup and restore into fresh destination repository
        let backupMgr = BackupManager()
        let archiveURL = try backupMgr.exportBackup(from: srcNoteRepo, to: backupRoot)

        let dstDB = try DatabaseManager(databaseURL: dstDir.appendingPathComponent("restored.sqlite"))
        let dstStore = AttachmentStore(baseURL: dstDir)
        let dstNoteRepo = NoteRepository(database: dstDB, attachmentStore: dstStore)
        try backupMgr.restoreBackup(from: archiveURL, into: dstNoteRepo)

        // 3. Verify 100% fidelity across all restored studios & files
        let dstStudyRepo = StudyRepository(database: dstDB)
        XCTAssertEqual(try dstStudyRepo.fetchAllDocuments().map(\.id), [studyDoc.id])
        let restoredExcerpts = try dstStudyRepo.fetchExcerpts(documentId: studyDoc.id)
        XCTAssertEqual(Set(restoredExcerpts.map(\.id)), [parentExcerpt.id, childExcerpt.id])
        XCTAssertEqual(restoredExcerpts.first(where: { $0.id == childExcerpt.id })?.parentId, parentExcerpt.id)
        XCTAssertEqual(try dstStudyRepo.fetchInkStrokes(documentId: studyDoc.id).count, 1)
        let restoredCards = try dstStudyRepo.fetchAllFlashcards()
        XCTAssertEqual(Set(restoredCards.map(\.id)), [flashcard.id, standaloneCard.id])
        XCTAssertTrue(fm.fileExists(atPath: dstDir.appendingPathComponent("StudyLibrary/Documents/paper.md").path))

        let dstPageRepo = BlockPageRepository(database: dstDB)
        let restoredPages = try dstPageRepo.fetchAllPages()
        XCTAssertEqual(Set(restoredPages.map(\.id)), [rootPage.id, subPage.id])
        XCTAssertEqual(try dstPageRepo.fetchPage(id: subPage.id)?.parentPageId, rootPage.id)

        let dstWsRepo = WorkspaceRepository(database: dstDB)
        XCTAssertEqual(try dstWsRepo.parentPageId(forDatabase: inlineDB.id), rootPage.id)
        XCTAssertEqual(try dstWsRepo.fetchAdvancedConfig(databaseId: inlineDB.id).formulas.first?.name, "Score2x")

        let dstMmRepo = MindMapRepository(database: dstDB)
        let restoredMM = try XCTUnwrap(try dstMmRepo.fetchDocument(id: mmDoc.id))
        XCTAssertEqual(restoredMM.structure, .logicChart)
        XCTAssertEqual(restoredMM.linkedStudyDocId, studyDoc.id)

        let dstClRepo = CrossLinkRepository(database: dstDB)
        let backlinks = try dstClRepo.resolvedBacklinks(for: .note, id: note.id)
        XCTAssertTrue(backlinks.contains(where: { $0.counterpart.entityId == mmDoc.id }))
    }
}
