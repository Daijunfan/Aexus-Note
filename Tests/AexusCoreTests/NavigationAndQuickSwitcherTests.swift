import XCTest
import SQLite3
@testable import AexusCore

final class NavigationAndQuickSwitcherTests: XCTestCase {

    // MARK: - NoteNavigationHistory Tests

    func testNavigationHistoryVisitBackForwardAndDeduplication() {
        var history = NoteNavigationHistory(maxEntries: 10)
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        XCTAssertNil(history.currentNoteId)
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        history.visit(a)
        history.visit(a) // consecutive duplicate ignored
        XCTAssertEqual(history.entries, [a])
        XCTAssertEqual(history.currentNoteId, a)
        XCTAssertFalse(history.canGoBack)

        history.visit(b)
        history.visit(c)
        XCTAssertEqual(history.entries, [a, b, c])
        XCTAssertTrue(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        // Go back c -> b -> a
        XCTAssertEqual(history.goBack(), b)
        XCTAssertEqual(history.currentNoteId, b)
        XCTAssertTrue(history.canGoBack)
        XCTAssertTrue(history.canGoForward)

        XCTAssertEqual(history.goBack(), a)
        XCTAssertFalse(history.canGoBack)
        XCTAssertTrue(history.canGoForward)
        XCTAssertNil(history.goBack())

        // Go forward a -> b, then branch to d (truncating c)
        XCTAssertEqual(history.goForward(), b)
        history.visit(d)
        XCTAssertEqual(history.entries, [a, b, d])
        XCTAssertEqual(history.currentNoteId, d)
        XCTAssertFalse(history.canGoForward)
    }

    func testNavigationHistorySkipsDeletedEntriesAndPrunes() {
        var history = NoteNavigationHistory(maxEntries: 10)
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()

        history.visit(a)
        history.visit(b)
        history.visit(c)
        history.visit(d)

        // Suppose b and c were deleted; going back from d skips directly to a
        let validIds: Set<UUID> = [a, d]
        XCTAssertTrue(history.canGoBack(validIds: validIds))
        XCTAssertEqual(history.goBack(validIds: validIds), a)
        XCTAssertFalse(history.canGoBack(validIds: validIds))
        XCTAssertTrue(history.canGoForward(validIds: validIds))
        XCTAssertEqual(history.goForward(validIds: validIds), d)

        // Prune collapses consecutive duplicates cleanly
        history.prune(keeping: validIds)
        XCTAssertEqual(history.entries, [a, d])
        XCTAssertEqual(history.currentNoteId, d)
    }

    func testNavigationHistoryRespectsMaxEntriesCap() {
        var history = NoteNavigationHistory(maxEntries: 3)
        let ids = (0..<6).map { _ in UUID() }
        for id in ids {
            history.visit(id)
        }
        XCTAssertEqual(history.entries.count, 3)
        XCTAssertEqual(history.entries, Array(ids.suffix(3)))
        XCTAssertEqual(history.currentNoteId, ids.last)
    }

    // MARK: - QuickSwitcherMatcher Tests

    func testQuickSwitcherRankingPrefersExactThenPrefixThenBoundaryThenFuzzy() {
        let exact = QuickSwitcherMatcher.score(query: "roadmap", title: "Roadmap")
        let prefix = QuickSwitcherMatcher.score(query: "roadmap", title: "Roadmap 2026")
        let boundary = QuickSwitcherMatcher.score(query: "roadmap", title: "Product Roadmap & Milestones")
        let substring = QuickSwitcherMatcher.score(query: "roadmap", title: "MyRoadmapNotes")
        let fuzzy = QuickSwitcherMatcher.score(query: "prms", title: "Product Roadmap Milestones")
        let miss = QuickSwitcherMatcher.score(query: "zzzz", title: "Product Roadmap")

        XCTAssertNotNil(exact)
        XCTAssertNotNil(prefix)
        XCTAssertNotNil(boundary)
        XCTAssertNotNil(substring)
        XCTAssertNotNil(fuzzy)
        XCTAssertNil(miss)

        XCTAssertGreaterThan(exact!, prefix!)
        XCTAssertGreaterThan(prefix!, boundary!)
        XCTAssertGreaterThan(boundary!, substring!)
        XCTAssertGreaterThan(substring!, fuzzy!)
    }

    func testQuickSwitcherMultiTokenTagsAndPinnedBoost() {
        let multi = QuickSwitcherMatcher.score(
            query: "budget math",
            title: "Monthly Budget",
            subtitle: "Personal",
            tags: ["math", "finance"]
        )
        XCTAssertNotNil(multi)

        let hashTagHit = QuickSwitcherMatcher.score(
            query: "#swift",
            title: "Architecture",
            tags: ["swift", "macos"]
        )
        let hashTagMiss = QuickSwitcherMatcher.score(
            query: "#swift",
            title: "Swift Notes",
            tags: ["notes"]
        )
        XCTAssertNotNil(hashTagHit)
        XCTAssertNil(hashTagMiss)

        let pinnedEmpty = QuickSwitcherMatcher.score(query: "", title: "Welcome", isPinned: true)
        let normalEmpty = QuickSwitcherMatcher.score(query: "", title: "Welcome", isPinned: false)
        XCTAssertGreaterThan(pinnedEmpty!, normalEmpty!)
    }

    // MARK: - Diagram Link Mutation Tests

    func testAddingAndRemovingNoteLinksRoundTripCleanly() {
        let sourceId = UUID()
        let targetA = UUID()
        let targetB = UUID()

        let folder = Folder(name: "Notes")
        let noteA = Note(id: targetA, folderId: folder.id, title: "Design Spec")
        let noteB = Note(id: targetB, folderId: folder.id, title: "Release Plan")

        var doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Overview")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Main thoughts.")])
            ])
        ])

        // Connect Overview -> Design Spec
        doc = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetA, targetTitle: "Design Spec")
        let links1 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(links1.map(\.targetNoteId), [targetA])

        // Adding duplicate link is idempotent
        let docDup = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetA, targetTitle: "Design Spec")
        XCTAssertEqual(docDup, doc)

        // Connect Overview -> Release Plan (appends neatly on the same trailing "→ " line)
        doc = LinkAndTagParser.addingNoteLink(to: doc, targetId: targetB, targetTitle: "Release Plan")
        let links2 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(Set(links2.map(\.targetNoteId)), Set([targetA, targetB]))

        // Disconnect Design Spec keeps Release Plan intact
        doc = LinkAndTagParser.removingNoteLink(from: doc, targetId: targetA, targetTitle: "Design Spec")
        let links3 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertEqual(links3.map(\.targetNoteId), [targetB])

        // Disconnect Release Plan removes the trailing "→ " line completely, preserving original body text
        doc = LinkAndTagParser.removingNoteLink(from: doc, targetId: targetB, targetTitle: "Release Plan")
        let links4 = LinkAndTagParser.extractLinks(sourceNoteId: sourceId, document: doc, knownNotes: [noteA, noteB])
        XCTAssertTrue(links4.isEmpty)
        let plain = LinkAndTagParser.renderPlainText(from: doc)
        XCTAssertTrue(plain.contains("Overview"))
        XCTAssertTrue(plain.contains("Main thoughts."))
        XCTAssertFalse(plain.contains("→"))
    }

    // MARK: - Per-Folder Note Manual Reordering & Anti-Accidental-Eject Explorer Drag Engine

    func testNoteReorderPersistsSortOrderAndManualPreferenceAndSurvivesBackupRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("aexus-reorder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("notes.sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)
        let store = AttachmentStore(baseURL: tempDir)
        let repo = NoteRepository(database: db, attachmentStore: store)

        let apiFolder = try repo.createFolder(name: "API-design")
        let otherFolder = try repo.createFolder(name: "prompts-design")

        let n2 = try repo.createNote(inFolder: apiFolder.id, title: "2.Orchestration")
        let n3 = try repo.createNote(inFolder: apiFolder.id, title: "3.White Board")
        let n1 = try repo.createNote(inFolder: apiFolder.id, title: "1.Ticket:")
        let foreign = try repo.createNote(inFolder: otherFolder.id, title: "AGENTS.md")

        XCTAssertEqual([n2.sortOrder, n3.sortOrder, n1.sortOrder], [0, 1, 2])
        XCTAssertNil(try repo.fetchFolder(id: apiFolder.id)?.sortPreference)

        // 1. Reorder inside same folder: [1.Ticket:, 2.Orchestration, 3.White Board]
        let assigned = try repo.reorderNotes(
            inFolder: apiFolder.id,
            orderedNoteIds: [n1.id, n2.id, n3.id]
        )
        XCTAssertEqual(assigned[n1.id], 0)
        XCTAssertEqual(assigned[n2.id], 1)
        XCTAssertEqual(assigned[n3.id], 2)
        XCTAssertEqual(try repo.fetchFolder(id: apiFolder.id)?.sortPreference, .manual)

        // 2. Editing a note preserves its custom `sortOrder`!
        var editedN3 = try XCTUnwrap(repo.fetchNote(id: n3.id))
        XCTAssertEqual(editedN3.sortOrder, 2)
        editedN3.document = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "3.White Board")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Updated body")])
            ])
        ])
        let savedN3 = try repo.saveNote(editedN3)
        XCTAssertEqual(savedN3.sortOrder, 2)

        // 3. Cross-folder insertion places foreign note at exact slot (index 1) atomically
        let crossAssigned = try repo.reorderNotes(
            inFolder: apiFolder.id,
            orderedNoteIds: [n1.id, foreign.id, n2.id, n3.id],
            movingNoteIds: [foreign.id]
        )
        XCTAssertEqual(crossAssigned[n1.id], 0)
        XCTAssertEqual(crossAssigned[foreign.id], 1)
        XCTAssertEqual(crossAssigned[n2.id], 2)
        XCTAssertEqual(crossAssigned[n3.id], 3)

        // 4. Reopen DB from disk -> exact folderId, sortOrder, and .manual preference survive restart
        let reopenedDB = try DatabaseManager(databaseURL: dbURL)
        let reopenedRepo = NoteRepository(database: reopenedDB, attachmentStore: store)
        XCTAssertEqual(try reopenedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        XCTAssertEqual(try reopenedRepo.fetchFolder(id: apiFolder.id)?.sortPreference, .manual)
        let fetchedInApi = try reopenedRepo.fetchAllNotes(includeDeleted: false)
            .filter { $0.folderId == apiFolder.id }
            .sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(fetchedInApi.map(\.id), [n1.id, foreign.id, n2.id, n3.id])
        XCTAssertEqual(fetchedInApi.map(\.sortOrder), [0, 1, 2, 3])
    }

    func testV2DatabaseMigratesToV3AddingNoteSortOrderNonDestructively() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("aexus-v2-v3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("legacy_v2.sqlite")
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &rawDB), SQLITE_OK)
        let folderId = UUID()
        let noteAId = UUID()
        let noteBId = UUID()
        let now = Date().timeIntervalSince1970
        let v2SQL = """
        CREATE TABLE folders (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_id TEXT,
            icon TEXT NOT NULL DEFAULT 'folder',
            color_hex TEXT,
            sort_order INTEGER NOT NULL DEFAULT 0,
            sort_preference TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL
        );
        CREATE TABLE notes (
            id TEXT PRIMARY KEY,
            folder_id TEXT NOT NULL,
            title TEXT NOT NULL,
            snippet TEXT NOT NULL,
            document_json BLOB,
            plain_text TEXT NOT NULL DEFAULT '',
            encrypted_payload BLOB,
            salt BLOB,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            is_locked INTEGER NOT NULL DEFAULT 0,
            is_quick_note INTEGER NOT NULL DEFAULT 0,
            is_deleted INTEGER NOT NULL DEFAULT 0,
            deleted_at REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            tags_json TEXT NOT NULL DEFAULT '[]',
            has_checklist INTEGER NOT NULL DEFAULT 0,
            has_attachments INTEGER NOT NULL DEFAULT 0,
            has_tables INTEGER NOT NULL DEFAULT 0,
            has_sketches INTEGER NOT NULL DEFAULT 0,
            has_links INTEGER NOT NULL DEFAULT 0,
            has_math INTEGER NOT NULL DEFAULT 0,
            word_count INTEGER NOT NULL DEFAULT 0,
            character_count INTEGER NOT NULL DEFAULT 0,
            thumbnail_attachment_id TEXT
        );
        INSERT INTO folders (id, name, icon, sort_order, created_at, updated_at)
        VALUES ('\(folderId.uuidString)', 'API-design', 'folder', 0, \(now), \(now));
        INSERT INTO notes (id, folder_id, title, snippet, plain_text, created_at, updated_at)
        VALUES ('\(noteAId.uuidString)', '\(folderId.uuidString)', '2.Orchestration', '', '', \(now), \(now));
        INSERT INTO notes (id, folder_id, title, snippet, plain_text, created_at, updated_at)
        VALUES ('\(noteBId.uuidString)', '\(folderId.uuidString)', '1.Ticket:', '', '', \(now), \(now));
        PRAGMA user_version = 2;
        """
        XCTAssertEqual(sqlite3_exec(rawDB, v2SQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        let migratedDB = try DatabaseManager(databaseURL: dbURL)
        XCTAssertEqual(try migratedDB.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        let repo = NoteRepository(database: migratedDB, attachmentStore: AttachmentStore(baseURL: tempDir))
        let assigned = try repo.reorderNotes(inFolder: folderId, orderedNoteIds: [noteBId, noteAId])
        XCTAssertEqual(assigned[noteBId], 0)
        XCTAssertEqual(assigned[noteAId], 1)
        XCTAssertEqual(try repo.fetchNote(id: noteBId)?.sortOrder, 0)
        XCTAssertEqual(try repo.fetchNote(id: noteAId)?.sortOrder, 1)
    }

    func testExplorerTreeDragEngineReordersWithinFolderAndNeverAccidentallyEjectsToRoot() {
        let rootId = UUID()
        let apiFolderId = UUID()
        let otherFolderId = UUID()
        let subFolderId = UUID()

        let n2 = UUID() // 2.Orchestration
        let n3 = UUID() // 3.White Board
        let n1 = UUID() // 1.Ticket:
        let looseNote = UUID() // philosophy
        let otherNote = UUID() // AGENTS.md

        let filesHeader = CGRect(x: 10, y: 10, width: 240, height: 28)
        let apiFolderRect = CGRect(x: 10, y: 40, width: 240, height: 36)
        let n2Rect = CGRect(x: 10, y: 78, width: 240, height: 34)
        let n3Rect = CGRect(x: 10, y: 114, width: 240, height: 34)
        let n1Rect = CGRect(x: 10, y: 150, width: 240, height: 34)
        let otherFolderRect = CGRect(x: 10, y: 186, width: 240, height: 36)
        let otherNoteRect = CGRect(x: 10, y: 224, width: 240, height: 34)
        let looseRect = CGRect(x: 10, y: 260, width: 240, height: 34)
        let emptyRootZone = CGRect(x: 10, y: 296, width: 240, height: 180)

        let folderFrames: [UUID: CGRect] = [
            apiFolderId: apiFolderRect,
            otherFolderId: otherFolderRect,
            subFolderId: CGRect(x: 10, y: 480, width: 240, height: 36)
        ]
        let noteRows: [ExplorerNoteRowGeometry] = [
            ExplorerNoteRowGeometry(noteId: n2, folderId: apiFolderId, frame: n2Rect),
            ExplorerNoteRowGeometry(noteId: n3, folderId: apiFolderId, frame: n3Rect),
            ExplorerNoteRowGeometry(noteId: n1, folderId: apiFolderId, frame: n1Rect),
            ExplorerNoteRowGeometry(noteId: otherNote, folderId: otherFolderId, frame: otherNoteRect),
            ExplorerNoteRowGeometry(noteId: looseNote, folderId: rootId, frame: looseRect)
        ]
        let orderedByFolder: [UUID: [UUID]] = [
            apiFolderId: [n2, n3, n1],
            otherFolderId: [otherNote],
            rootId: [looseNote]
        ]

        func resolve(_ loc: CGPoint, payload: ExplorerTreeDragPayload) -> ExplorerTreeDropTarget? {
            ExplorerTreeDragEngine.resolveDropTarget(
                at: loc,
                payload: payload,
                treeBoundsSize: CGSize(width: 260, height: 520),
                rootFolderId: rootId,
                folderRowFrames: folderFrames,
                noteRows: noteRows,
                filesHeaderFrame: filesHeader,
                emptyRootZoneFrame: emptyRootZone,
                orderedNoteIdsByFolder: orderedByFolder,
                isDescendantFolder: { candidate, ancestor in
                    candidate == subFolderId && ancestor == apiFolderId
                }
            )
        }

        let dragN1 = ExplorerTreeDragPayload.note(id: n1, title: "1.Ticket:", sourceFolderId: apiFolderId)
        let dragN3 = ExplorerTreeDragPayload.note(id: n3, title: "3.White Board", sourceFolderId: apiFolderId)

        // 1. Slight drag over self MUST be nil (NEVER .workspaceRoot!)
        XCTAssertNil(resolve(CGPoint(x: 90, y: n3Rect.midY + 4), payload: dragN3))
        XCTAssertNil(resolve(CGPoint(x: 90, y: n1Rect.midY - 3), payload: dragN1))

        // 2. Dragging 1.Ticket: onto top half of 2.Orchestration -> .noteInsertion(.top) in API-design!
        let topTarget = resolve(CGPoint(x: 100, y: n2Rect.minY + 6), payload: dragN1)
        XCTAssertEqual(topTarget, .noteInsertion(targetNoteId: n2, folderId: apiFolderId, edge: .top))
        XCTAssertEqual(
            ExplorerTreeDragEngine.reorderedNoteIds(currentOrder: [n2, n3, n1], movingIds: [n1], targetNoteId: n2, edge: .top),
            [n1, n2, n3]
        )

        // 3. Dragging 1.Ticket: onto bottom half of 2.Orchestration -> between n2 and n3
        let midTarget = resolve(CGPoint(x: 100, y: n2Rect.maxY - 6), payload: dragN1)
        XCTAssertEqual(midTarget, .noteInsertion(targetNoteId: n2, folderId: apiFolderId, edge: .bottom))
        XCTAssertEqual(
            ExplorerTreeDragEngine.reorderedNoteIds(currentOrder: [n2, n3, n1], movingIds: [n1], targetNoteId: n2, edge: .bottom),
            [n2, n1, n3]
        )

        // 4. No-op adjacent edge: dragging 1.Ticket: (index 2) onto bottom half of 3.White Board (index 1) -> nil (no change)
        XCTAssertNil(resolve(CGPoint(x: 100, y: n3Rect.maxY - 4), payload: dragN1))

        // 5. Dragging 1.Ticket: into the bottom 35% of its own parent folder header -> inserts at slot #1
        XCTAssertEqual(
            resolve(CGPoint(x: 100, y: apiFolderRect.maxY - 4), payload: dragN1),
            .noteInsertion(targetNoteId: n2, folderId: apiFolderId, edge: .top)
        )
        // Upper half of own parent folder header -> nil (stays in folder, NEVER ejects to root!)
        XCTAssertNil(resolve(CGPoint(x: 100, y: apiFolderRect.minY + 8), payload: dragN1))

        // 6. Dragging into the 2pt gap between sibling notes inside API-design -> snaps cleanly to sibling, NEVER .workspaceRoot!
        let gapTarget = resolve(CGPoint(x: 100, y: 113), payload: dragN1)
        XCTAssertNotEqual(gapTarget, .workspaceRoot)

        // 7. Dragging onto another folder -> .folder(otherFolderId); onto another folder's note -> .noteInsertion in otherFolderId
        XCTAssertEqual(resolve(CGPoint(x: 100, y: otherFolderRect.midY), payload: dragN1), .folder(otherFolderId))
        XCTAssertEqual(
            resolve(CGPoint(x: 100, y: otherNoteRect.minY + 5), payload: dragN1),
            .noteInsertion(targetNoteId: otherNote, folderId: otherFolderId, edge: .top)
        )

        // 8. Grazing top 10pt of emptyRootZone -> nil (buffer prevents accidental ejection when dropping below last row)
        XCTAssertNil(resolve(CGPoint(x: 100, y: emptyRootZone.minY + 8), payload: dragN1))

        // 9. Deliberately dragging onto FILES header OR deep inside emptyRootZone -> .workspaceRoot
        XCTAssertEqual(resolve(CGPoint(x: 80, y: filesHeader.midY), payload: dragN1), .workspaceRoot)
        XCTAssertEqual(resolve(CGPoint(x: 80, y: emptyRootZone.minY + 30), payload: dragN1), .workspaceRoot)

        // 10. Dragging a subfolder over note rows NEVER accidentally ejects it to Top Level
        let dragSub = ExplorerTreeDragPayload.folder(id: subFolderId, name: "Sub", sourceParentId: apiFolderId)
        XCTAssertNil(resolve(CGPoint(x: 100, y: n2Rect.midY), payload: dragSub))
        XCTAssertEqual(resolve(CGPoint(x: 100, y: otherFolderRect.midY), payload: dragSub), .folder(otherFolderId))
        XCTAssertEqual(resolve(CGPoint(x: 100, y: filesHeader.midY), payload: dragSub), .workspaceRoot)
    }
}
