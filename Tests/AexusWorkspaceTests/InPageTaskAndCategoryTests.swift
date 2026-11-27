import Foundation
import XCTest
@testable import AexusCore
@testable import AexusWorkspace

final class InPageTaskAndCategoryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusInPageTaskTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeRepositories() throws -> (DatabaseManager, NoteRepository, WorkspaceRepository) {
        let dbURL = tempDir.appendingPathComponent("\(UUID().uuidString).sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)
        return (db, NoteRepository(database: db), WorkspaceRepository(database: db))
    }

    // MARK: - TaskCategory CRUD, Reordering & Deletion

    func testTaskCategoryCRUDReorderingAndDeletion() throws {
        let (_, noteRepo, _) = try makeRepositories()

        XCTAssertTrue(try noteRepo.fetchTaskCategories().isEmpty)

        // Create categories
        let research = try noteRepo.createTaskCategory(
            name: "Web-Research",
            icon: "sparkles",
            colorHex: "#5856D6"
        )
        let eng = try noteRepo.createTaskCategory(
            name: "Web-Eng",
            icon: "hammer.fill",
            colorHex: "#007AFF"
        )
        let antiEng = try noteRepo.createTaskCategory(
            name: "Anti-Eng",
            icon: "bolt.shield.fill",
            colorHex: "#FF9500"
        )

        var categories = try noteRepo.fetchTaskCategories()
        XCTAssertEqual(categories.map(\.id), [research.id, eng.id, antiEng.id])
        XCTAssertEqual(categories.map(\.sortOrder), [0, 1, 2])

        // Update category name, icon, and color
        var updatedEng = eng
        updatedEng.name = "Platform-Eng"
        updatedEng.icon = "wrench.and.screwdriver.fill"
        updatedEng.colorHex = "#34C759"
        try noteRepo.updateTaskCategory(updatedEng)

        categories = try noteRepo.fetchTaskCategories()
        let fetchedEng = try XCTUnwrap(categories.first(where: { $0.id == eng.id }))
        XCTAssertEqual(fetchedEng.name, "Platform-Eng")
        XCTAssertEqual(fetchedEng.icon, "wrench.and.screwdriver.fill")
        XCTAssertEqual(fetchedEng.colorHex, "#34C759")

        // Reorder categories
        try noteRepo.reorderTaskCategories([antiEng.id, research.id, eng.id])
        categories = try noteRepo.fetchTaskCategories()
        XCTAssertEqual(categories.map(\.id), [antiEng.id, research.id, eng.id])
        XCTAssertEqual(categories.map(\.sortOrder), [0, 1, 2])

        // Delete category
        try noteRepo.deleteTaskCategory(id: research.id)
        categories = try noteRepo.fetchTaskCategories()
        XCTAssertEqual(categories.map(\.id), [antiEng.id, eng.id])
    }

    // MARK: - IndexedNoteTask Filtering & In-Page Task Metadata Persistence

    func testInPageTaskMetadataPersistenceAndIndexedTaskFiltering() throws {
        let (_, noteRepo, _) = try makeRepositories()

        let workFolder = try noteRepo.createFolder(name: "Work", parentId: nil)
        let personalFolder = try noteRepo.createFolder(name: "Personal", parentId: nil)

        let catResearch = try noteRepo.createTaskCategory(name: "Research", icon: "sparkles", colorHex: "#5856D6")
        let catEng = try noteRepo.createTaskCategory(name: "Engineering", icon: "hammer.fill", colorHex: "#007AFF")

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let completedTime = Date(timeIntervalSince1970: 1_760_000_000)

        let p1 = RichParagraph(
            style: .checklist,
            runs: [TextRun(text: "Draft RFC for v5 schema")],
            isChecked: false,
            indentLevel: 0,
            taskMeta: TaskMetadata(
                categoryId: catResearch.id,
                dueDate: yesterday,
                hasTime: false,
                priority: .high,
                isFlagged: true,
                completedAt: nil
            )
        )
        let p2 = RichParagraph(
            style: .checklist,
            runs: [TextRun(text: "Benchmark SQLite index")],
            isChecked: true,
            indentLevel: 1,
            taskMeta: TaskMetadata(
                categoryId: catEng.id,
                dueDate: today,
                hasTime: true,
                priority: .medium,
                isFlagged: false,
                completedAt: completedTime
            )
        )

        var workNote = try noteRepo.createNote(inFolder: workFolder.id, title: "Roadmap")
        workNote.document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [TextRun(text: "Roadmap")]),
                p1,
                p2
            ])
        ])
        workNote = try noteRepo.saveNote(workNote)

        let p3 = RichParagraph(
            style: .checklist,
            runs: [TextRun(text: "Buy coffee beans")],
            isChecked: false,
            indentLevel: 0,
            taskMeta: TaskMetadata(
                categoryId: nil,
                dueDate: nil,
                hasTime: false,
                priority: .low,
                isFlagged: false,
                completedAt: nil
            )
        )
        var personalNote = try noteRepo.createNote(inFolder: personalFolder.id, title: "Errands")
        personalNote.document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [TextRun(text: "Errands")]),
                p3
            ])
        ])
        personalNote = try noteRepo.saveNote(personalNote)

        func paragraphs(in doc: NoteDocument) -> [RichParagraph] {
            doc.segments.flatMap { seg -> [RichParagraph] in
                if case .richText(_, let paras) = seg { return paras }
                return []
            }
        }

        // Verify roundtrip persistence of TaskMetadata on RichParagraph
        let reloadedWorkNote = try XCTUnwrap(try noteRepo.fetchNote(id: workNote.id))
        let reloadedParagraphs = paragraphs(in: reloadedWorkNote.document)
        let reloadedP1 = try XCTUnwrap(reloadedParagraphs.first(where: { $0.id == p1.id }))
        XCTAssertEqual(reloadedP1.taskMeta?.categoryId, catResearch.id)
        XCTAssertEqual(reloadedP1.taskMeta?.priority, .high)
        XCTAssertEqual(reloadedP1.taskMeta?.isFlagged, true)
        XCTAssertEqual(reloadedP1.taskMeta?.hasVisibleChips, true)

        let reloadedP2 = try XCTUnwrap(reloadedParagraphs.first(where: { $0.id == p2.id }))
        XCTAssertEqual(reloadedP2.isChecked, true)
        XCTAssertEqual(reloadedP2.taskMeta?.categoryId, catEng.id)
        XCTAssertEqual(reloadedP2.taskMeta?.hasTime, true)
        XCTAssertEqual(reloadedP2.taskMeta?.completedAt, completedTime)

        // Filter indexed tasks: all tasks (including completed)
        let allIndexed = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)
        XCTAssertEqual(allIndexed.count, 3)

        // Filter: exclude completed
        let openIndexed = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: false)
        XCTAssertEqual(Set(openIndexed.map(\.paragraphId)), [p1.id, p3.id])

        // Filter by categoryId
        let researchTasks = try noteRepo.fetchIndexedTasks(categoryId: catResearch.id, folderId: nil, includeCompleted: true)
        XCTAssertEqual(researchTasks.map(\.paragraphId), [p1.id])
        XCTAssertTrue(researchTasks[0].isOverdue())
        XCTAssertEqual(researchTasks[0].priority, .high)
        XCTAssertTrue(researchTasks[0].isFlagged)

        // Filter by folderId
        let workTasks = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: workFolder.id, includeCompleted: true)
        XCTAssertEqual(Set(workTasks.map(\.paragraphId)), [p1.id, p2.id])

        let personalTasks = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: personalFolder.id, includeCompleted: true)
        XCTAssertEqual(personalTasks.map(\.paragraphId), [p3.id])

        // Deleting a category clears taskMeta.categoryId in unlocked notes and in note_tasks_index
        try noteRepo.deleteTaskCategory(id: catResearch.id)
        let afterDeleteResearch = try noteRepo.fetchIndexedTasks(categoryId: catResearch.id, folderId: nil, includeCompleted: true)
        XCTAssertTrue(afterDeleteResearch.isEmpty)

        let noteAfterCatDelete = try XCTUnwrap(try noteRepo.fetchNote(id: workNote.id))
        let clearedP1 = try XCTUnwrap(paragraphs(in: noteAfterCatDelete.document).first(where: { $0.id == p1.id }))
        XCTAssertNil(clearedP1.taskMeta?.categoryId)
        XCTAssertEqual(clearedP1.taskMeta?.priority, .high)
        XCTAssertEqual(clearedP1.taskMeta?.isFlagged, true)

        // Soft-deleting a note removes its tasks from the index; restoring brings them back
        try noteRepo.softDeleteNote(id: workNote.id)
        let afterSoftDelete = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)
        XCTAssertEqual(afterSoftDelete.map(\.paragraphId), [p3.id])

        try noteRepo.restoreNote(id: workNote.id)
        let afterRestore = try noteRepo.fetchIndexedTasks(categoryId: nil, folderId: nil, includeCompleted: true)
        XCTAssertEqual(afterRestore.count, 3)
    }
}
