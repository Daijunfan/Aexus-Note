import Foundation
import XCTest
@testable import AexusCore

final class V2Lane02SummaryTests: XCTestCase {
    private var directory: URL!
    private var db: DatabaseManager!
    private var notes: NoteRepository!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusV2Lane02-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: directory.appendingPathComponent("summary.sqlite"))
        notes = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: directory))
    }

    override func tearDownWithError() throws {
        notes = nil
        db = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func storedDocument(_ id: UUID) throws -> Data? {
        try db.read { connection in
            try connection.queryOne(
                "SELECT document_json FROM notes WHERE id = ?;", params: [.uuid(id)]
            ) { $0.blob(0) } ?? nil
        }
    }

    func testNoteSummariesMatchFullProjectionWithoutChangingBodies() throws {
        let normal = try notes.createNote(document: .fromPlainText("Visible\nOriginal body #visible"))
        let locked = try notes.createNote(document: .fromPlainText("Locked\nStored body #hidden"))
        let deleted = try notes.createNote(document: .fromPlainText("Deleted\nRetained trash body"))
        try notes.softDeleteNote(id: deleted.id)
        try db.inTransaction { connection in
            try connection.run(
                "UPDATE notes SET is_pinned = 1, updated_at = 1000 WHERE id = ?;",
                params: [.uuid(normal.id)]
            )
            try connection.run(
                """
                UPDATE notes SET is_locked = 1, snippet = 'hidden snippet',
                    tags_json = '["hidden"]', has_math = 1, updated_at = 3000 WHERE id = ?;
                """,
                params: [.uuid(locked.id)]
            )
            try connection.run(
                "UPDATE notes SET updated_at = 2000, deleted_at = 4000 WHERE id = ?;",
                params: [.uuid(deleted.id)]
            )
        }
        let lockedBody = try storedDocument(locked.id)
        XCTAssertNotNil(lockedBody)
        let fullBefore = try notes.fetchAllNotes(includeDeleted: true)
        let summaries = try notes.fetchNoteSummaries(includeDeleted: true)
        XCTAssertEqual(summaries, fullBefore.map { NoteSummary($0) })
        XCTAssertEqual(summaries.map(\.id), [normal.id, locked.id, deleted.id])
        XCTAssertEqual(
            try notes.fetchNoteSummaries(),
            fullBefore.filter { !$0.isDeleted }.map { NoteSummary($0) }
        )
        XCTAssertEqual(
            try notes.fetchNoteSummaries(inFolder: normal.folderId, includeDeleted: true),
            try notes.fetchNotes(inFolder: normal.folderId, includeDeleted: true).map { NoteSummary($0) }
        )
        XCTAssertEqual(
            try notes.fetchRecentlyDeletedNoteSummaries(),
            try notes.fetchRecentlyDeletedNotes().map { NoteSummary($0) }
        )
        let lockedSummary = try XCTUnwrap(summaries.first { $0.id == locked.id })
        XCTAssertTrue(lockedSummary.isLocked)
        XCTAssertTrue(lockedSummary.hasMath)
        XCTAssertEqual(lockedSummary.snippet, "")
        XCTAssertEqual(lockedSummary.tags, [])
        XCTAssertEqual(try notes.fetchNoteSummary(id: locked.id), lockedSummary)
        XCTAssertEqual(try notes.fetchAllNotes(includeDeleted: true), fullBefore)
        XCTAssertEqual(try notes.fetchNote(id: normal.id)?.document, normal.document)
        XCTAssertEqual(try notes.fetchNote(id: deleted.id)?.document, deleted.document)
        XCTAssertEqual(try storedDocument(locked.id), lockedBody)

        try db.perform { connection in
            try connection.run("UPDATE notes SET tags_json = '[1]' WHERE id = ?;", params: [.uuid(normal.id)])
        }
        let malformed = try XCTUnwrap(notes.fetchNote(id: normal.id))
        XCTAssertEqual(try notes.fetchNoteSummary(id: normal.id), NoteSummary(malformed))
        XCTAssertTrue(malformed.tags.isEmpty)
    }

    func testThreeChunkSummaryFetchPreservesFlagsOrderAndDeduplication() throws {
        let seed = try notes.createNote(document: .fromPlainText("Seed\nA nonempty document #bulk"))
        let ids = (0..<925).map { _ in UUID() }
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        try db.inTransaction { connection in
            for (index, id) in ids.enumerated() {
                let updatedAt = epoch.addingTimeInterval(Double(index))
                let isDeleted = index.isMultiple(of: 11)
                try connection.run(
                    """
                    INSERT INTO notes (
                        id, folder_id, title, snippet, document_json, plain_text,
                        is_pinned, is_locked, is_quick_note, is_deleted, deleted_at,
                        created_at, updated_at, tags_json,
                        has_checklist, has_attachments, has_tables, has_sketches, has_links, has_math,
                        word_count, character_count, thumbnail_attachment_id, sort_order
                    )
                    SELECT ?, folder_id, title, snippet, document_json, plain_text,
                           ?, ?, ?, ?, ?, created_at, ?, tags_json, ?, ?, ?, ?, ?, ?,
                           word_count, character_count, thumbnail_attachment_id, ?
                    FROM notes WHERE id = ?;
                    """,
                    params: [
                        .uuid(id), .bool(index.isMultiple(of: 7)), .bool(index.isMultiple(of: 13)),
                        .bool(index.isMultiple(of: 5)), .bool(isDeleted),
                        isDeleted ? .date(updatedAt) : .null, .date(updatedAt),
                        .bool(index.isMultiple(of: 2)), .bool(index.isMultiple(of: 3)),
                        .bool(index.isMultiple(of: 4)), .bool(index.isMultiple(of: 5)),
                        .bool(index.isMultiple(of: 6)), .bool(index.isMultiple(of: 7)),
                        .int(Int64(ids.count - index)), .uuid(seed.id)
                    ]
                )
            }
        }
        let requested = Array(ids.reversed()) + [ids[0], ids[450], ids[900], UUID()]
        for includeDeleted in [false, true] {
            let full = try notes.fetchNotes(ids: requested, includeDeleted: includeDeleted)
            let projected = try notes.fetchNoteSummaries(ids: requested, includeDeleted: includeDeleted)
            XCTAssertEqual(projected, full.map { NoteSummary($0) })
            XCTAssertEqual(Set(projected.map(\.id)).count, projected.count)
            if includeDeleted {
                XCTAssertEqual(Set(projected.map(\.id)), Set(ids))
            } else {
                XCTAssertFalse(projected.contains { $0.isDeleted })
                XCTAssertEqual(projected.count, ids.indices.filter { !$0.isMultiple(of: 11) }.count)
            }
        }
        XCTAssertTrue(try notes.fetchNoteSummaries(ids: []).isEmpty)
    }

    func testBlockSummariesPreserveMalformedSyncedSourceVisibility() throws {
        let pages = BlockPageRepository(database: db)
        let visible = try pages.createPage(title: "Visible", blocks: [.paragraph("Preserved page body")])
        let hidden = try pages.createPage(
            title: "Hidden source", properties: [BlockPage.syncedSourcePropertyKey: "true"]
        )
        let malformed = try pages.createPage(title: "Malformed properties")
        try db.inTransaction { connection in
            try connection.run(
                "UPDATE block_pages SET icon = ? WHERE id = ?;",
                params: [.text("  doc.text  "), .uuid(visible.id)]
            )
            try connection.run(
                "UPDATE block_pages SET properties_json = ? WHERE id = ?;",
                params: [.text(#"{"_syncedSource":"true","unexpected":1}"#), .uuid(malformed.id)]
            )
        }
        let full = try pages.fetchAllPages()
        let summaries = try pages.fetchPageSummaries()
        XCTAssertEqual(summaries.map(\.id), full.map(\.id))
        XCTAssertFalse(summaries.contains { $0.id == hidden.id })
        XCTAssertTrue(summaries.contains { $0.id == malformed.id })
        XCTAssertEqual(summaries.first { $0.id == visible.id }?.icon, "doc.text")
        let includingSources = try pages.fetchPageSummaries(includeSyncedSources: true)
        XCTAssertEqual(
            includingSources.map(\.id),
            try pages.fetchAllPages(includeSyncedSources: true).map(\.id)
        )
        XCTAssertEqual(includingSources.first { $0.id == hidden.id }?.isSyncedSource, true)
        XCTAssertEqual(includingSources.first { $0.id == malformed.id }?.isSyncedSource, false)
        XCTAssertEqual(try pages.fetchPage(id: visible.id)?.blocks, visible.blocks)
    }

    func testStudySummariesPreserveNormalizationAndMetadataFallbacks() throws {
        let studies = StudyRepository(database: db)
        let document = try studies.createDocument(
            title: "Legacy document", filePath: directory.appendingPathComponent("legacy.PDF").path
        )
        let metadata = #"{"tags":["research"],"sourceURL":"https://www.example.test/paper","fileExtension":"md"}"#
        try db.perform { connection in
            try connection.run(
                """
                UPDATE study_documents SET format = 'TEXT', paper_tone = 'night',
                    page_count = 0, current_page = -8, reading_progress = 4,
                    source_url = '  ', file_extension = ' ..TXT.. ', metadata_json = ?
                WHERE id = ?;
                """,
                params: [.text(metadata), .uuid(document.id)]
            )
        }
        let full = try XCTUnwrap(studies.fetchDocument(id: document.id))
        let summary = try XCTUnwrap(studies.fetchDocumentSummaries().first)
        XCTAssertEqual(summary.id, full.id)
        XCTAssertEqual(summary.format, .plainText)
        XCTAssertEqual(summary.paperTone, .dark)
        XCTAssertEqual(summary.pageCount, 1)
        XCTAssertEqual(summary.currentPage, 0)
        XCTAssertEqual(summary.readingProgress, 1)
        XCTAssertEqual(summary.sourceURL, full.sourceURL)
        XCTAssertEqual(summary.sourceDomain, full.sourceDomain)
        XCTAssertEqual(summary.resolvedFileExtension, full.resolvedFileExtension)
        XCTAssertEqual(summary.resolvedFileExtension, "txt")
        XCTAssertEqual(summary.tags, ["research"])

        try db.perform { connection in
            try connection.run(
                "UPDATE study_documents SET file_extension = ' . pdf . ' WHERE id = ?;",
                params: [.uuid(document.id)]
            )
        }
        let spaced = try XCTUnwrap(studies.fetchDocumentSummaries().first)
        XCTAssertEqual(spaced.resolvedFileExtension, "pdf")
        XCTAssertEqual(
            spaced.resolvedFileExtension,
            try studies.fetchDocument(id: document.id)?.resolvedFileExtension
        )

        let malformed = #"{"tags":[1],"sourceURL":"https://must-not-survive.test/paper"}"#
        try db.perform { connection in
            try connection.run(
                "UPDATE study_documents SET source_url = NULL, file_extension = NULL, metadata_json = ? WHERE id = ?;",
                params: [.text(malformed), .uuid(document.id)]
            )
        }
        let fallback = try XCTUnwrap(studies.fetchDocumentSummaries().first)
        XCTAssertNil(fallback.sourceURL)
        XCTAssertTrue(fallback.tags.isEmpty)
        XCTAssertEqual(fallback.resolvedFileExtension, "pdf")
        XCTAssertEqual(try studies.fetchDocument(id: document.id)?.metadataJSON, malformed)
    }

    func testCanvasStudioSummariesNormalizeMetadataWithoutChangingPayloads() throws {
        let maps = MindMapRepository(database: db)
        let map = try maps.createDocument(title: "Map")
        let drawings = DrawioRepository(database: db)
        let drawing = try drawings.createDiagram(title: "Drawing", svgPreview: "<svg/>")
        try db.inTransaction { connection in
            try connection.run(
                "UPDATE mindmap_documents SET icon = '', structure_raw = '', theme_id = '', node_count = 999 WHERE id = ?;",
                params: [.uuid(map.id)]
            )
            try connection.run(
                "UPDATE drawio_diagrams SET page_count = 0, auto_bind_new_nodes = 0, sync_edges_to_links = 0 WHERE id = ?;",
                params: [.uuid(drawing.id)]
            )
        }
        let fullMap = try XCTUnwrap(maps.fetchDocument(id: map.id))
        let mapSummary = try XCTUnwrap(maps.fetchDocumentSummaries().first)
        XCTAssertEqual(mapSummary.icon, fullMap.icon)
        XCTAssertEqual(mapSummary.icon, "arrow.triangle.branch")
        XCTAssertEqual(mapSummary.structureRaw, fullMap.structureRaw)
        XCTAssertEqual(mapSummary.themeId, fullMap.themeId)
        XCTAssertEqual(mapSummary.themeId, "classicPaper")
        XCTAssertEqual(mapSummary.storedNodeCount, 999)
        XCTAssertEqual(fullMap.nodeCount, fullMap.nodes.count)
        XCTAssertNotEqual(mapSummary.storedNodeCount, fullMap.nodeCount)
        XCTAssertEqual(try maps.fetchDocument(id: map.id)?.nodes, fullMap.nodes)
        let fullDrawing = try XCTUnwrap(drawings.fetchDiagram(id: drawing.id))
        let drawingSummary = try XCTUnwrap(drawings.fetchDiagramSummaries().first)
        XCTAssertEqual(drawingSummary.id, fullDrawing.id)
        XCTAssertEqual(drawingSummary.pageCount, 1)
        XCTAssertEqual(drawingSummary.pageCount, fullDrawing.pageCount)
        XCTAssertFalse(drawingSummary.autoBindNewNodes)
        XCTAssertFalse(drawingSummary.syncEdgesToNoteLinks)
        XCTAssertEqual(fullDrawing.xmlContent, drawing.xmlContent)
        XCTAssertEqual(fullDrawing.svgPreview, drawing.svgPreview)
    }

    func testConcurrentColdRepositoriesCreateOneDefaultFolder() throws {
        let secondDatabase = try DatabaseManager(databaseURL: directory.appendingPathComponent("summary.sqlite"))
        let firstDatabase = try XCTUnwrap(db)
        let repositories = (0..<24).map { index in
            NoteRepository(
                database: index.isMultiple(of: 2) ? firstDatabase : secondDatabase,
                attachmentStore: AttachmentStore(baseURL: directory)
            )
        }
        let results = DefaultFolderResults()
        DispatchQueue.concurrentPerform(iterations: repositories.count) { index in
            do { results.append(id: try repositories[index].defaultNotesFolder().id) }
            catch { results.append(error: String(describing: error)) }
        }
        let snapshot = results.snapshot()
        XCTAssertTrue(snapshot.errors.isEmpty, snapshot.errors.joined(separator: "\n"))
        XCTAssertEqual(snapshot.ids.count, repositories.count)
        XCTAssertEqual(Set(snapshot.ids).count, 1)
        let roots = try notes.fetchAllFolders().filter { $0.name == "Notes" && $0.parentId == nil }
        XCTAssertEqual(roots.count, 1)
        XCTAssertEqual(roots.first?.id, snapshot.ids.first)
        let metadata = try XCTUnwrap(db.metadataValue(forKey: "default_notes_folder_id"))
        XCTAssertEqual(String(data: metadata, encoding: .utf8), snapshot.ids.first?.uuidString)
    }

    func testDefaultFolderRetainsMetadataPreferenceAndRepairsStaleIDs() throws {
        let parent = try notes.createFolder(name: "Parent")
        let preferred = try notes.createFolder(name: "Renamed default", parentId: parent.id)
        try db.setMetadataValue(
            Data(preferred.id.uuidString.lowercased().utf8), forKey: "default_notes_folder_id"
        )
        let repository = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: directory))
        XCTAssertEqual(try repository.defaultNotesFolder().id, preferred.id)
        let firstRoot = try notes.createFolder(name: "Notes", sortOrder: -10)
        _ = try notes.createFolder(name: "Notes", sortOrder: 10)
        _ = try notes.createFolder(name: "Notes", parentId: parent.id, sortOrder: -100)
        try db.setMetadataValue(Data(UUID().uuidString.utf8), forKey: "default_notes_folder_id")
        let fresh = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: directory))
        XCTAssertEqual(try fresh.defaultNotesFolder().id, firstRoot.id)
        let roots = try notes.fetchAllFolders().filter { $0.name == "Notes" && $0.parentId == nil }
        XCTAssertEqual(roots.count, 2)
        let metadata = try XCTUnwrap(db.metadataValue(forKey: "default_notes_folder_id"))
        XCTAssertEqual(String(data: metadata, encoding: .utf8), firstRoot.id.uuidString)
        let reentrant = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: directory))
        XCTAssertEqual(try db.inTransaction { _ in try reentrant.defaultNotesFolder().id }, firstRoot.id)
    }

    private final class DefaultFolderResults: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [UUID] = []
        private var errors: [String] = []

        func append(id: UUID) {
            lock.lock()
            ids.append(id)
            lock.unlock()
        }

        func append(error: String) {
            lock.lock()
            errors.append(error)
            lock.unlock()
        }

        func snapshot() -> (ids: [UUID], errors: [String]) {
            lock.lock()
            defer { lock.unlock() }
            return (ids, errors)
        }
    }
}
