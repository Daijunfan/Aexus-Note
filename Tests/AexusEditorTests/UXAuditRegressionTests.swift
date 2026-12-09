import XCTest
import AppKit
import AexusCore
@testable import AexusEditor

@MainActor
final class UXAuditRegressionTests: XCTestCase {
    private func makeEditor(paragraphs: [RichParagraph], settings: AppSettings = AppSettings()) -> AppleNotesTextView {
        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 0, y: 0, width: 720, height: 320))
        tv.isEditable = true
        tv.loadParagraphs(paragraphs, settings: settings, resetSelection: true)
        return tv
    }

    func testDeleteToBeginningOfLineAndBackspacePreserveChecklistTaskMeta() {
        let meta = TaskMetadata(dueDate: Date(timeIntervalSince1970: 1_800_000_000), priority: .high, isFlagged: true)
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "Header")]),
            RichParagraph(style: .checklist, runs: [TextRun(text: "Ship fix")], taskMeta: meta)
        ])
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
        tv.deleteToBeginningOfLine(nil)

        let afterCmdDelete = tv.currentParagraphs()
        XCTAssertEqual(afterCmdDelete.count, 2)
        XCTAssertEqual(afterCmdDelete[1].style, .checklist)
        XCTAssertEqual(afterCmdDelete[1].plainText, "")
        XCTAssertEqual(afterCmdDelete[1].taskMeta?.priority, .high)
        XCTAssertEqual(afterCmdDelete[1].taskMeta?.isFlagged, true)

        let tv2 = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "Header")]),
            RichParagraph(style: .checklist, runs: [TextRun(text: "X")], taskMeta: meta)
        ])
        tv2.setSelectedRange(NSRange(location: tv2.textStorage!.length, length: 0))
        tv2.deleteBackward(nil)

        let afterBackspace = tv2.currentParagraphs()
        XCTAssertEqual(afterBackspace.count, 2)
        XCTAssertEqual(afterBackspace[1].style, .checklist)
        XCTAssertEqual(afterBackspace[1].taskMeta?.priority, .high)
        XCTAssertEqual(afterBackspace[1].taskMeta?.isFlagged, true)
    }

    func testDeleteBackwardDoesNotMergeIntoCollapsedHeadingHiddenRange() {
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .heading, runs: [TextRun(text: "Section")], isCollapsed: true),
            RichParagraph(style: .body, runs: [TextRun(text: "Hidden detail")]),
            RichParagraph(style: .heading, runs: [TextRun(text: "Next Visible")])
        ])
        let full = tv.textStorage!.string as NSString
        let nextRange = full.range(of: "Next Visible")
        XCTAssertNotEqual(nextRange.location, NSNotFound)
        tv.setSelectedRange(NSRange(location: nextRange.location, length: 0))
        tv.deleteBackward(nil)

        let texts = tv.currentParagraphs().map(\.plainText)
        XCTAssertEqual(texts, ["Section", "Hidden detail", "Next Visible"])
    }

    func testInsertNewlineDoesNotTriggerMarkdownBlockWhenSelectionNonEmpty() {
        var settings = AppSettings()
        settings.enableMarkdownShortcuts = true
        let tv = makeEditor(paragraphs: [
            RichParagraph(style: .body, runs: [TextRun(text: "---")])
        ], settings: settings)
        var dividerInserted = false
        tv.onInsertDividerRequested = { dividerInserted = true }
        tv.setSelectedRange(NSRange(location: 0, length: 3))
        tv.insertNewline(nil)
        XCTAssertFalse(dividerInserted)
    }

    func testResetForReusedNoteCancelsPendingCoalescedDocumentEmit() {
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        let tv = makeEditor(paragraphs: [RichParagraph(style: .body, runs: [TextRun(text: "Note A")])])
        window.contentView = tv
        var emitCount = 0
        tv.onParagraphsChange = { _ in emitCount += 1 }
        tv.scheduleCoalescedDocumentChange()
        XCTAssertTrue(tv.hasPendingDocumentChange)
        tv.resetForReusedNote()
        XCTAssertFalse(tv.hasPendingDocumentChange)
        RunLoop.current.run(until: Date().addingTimeInterval(0.22))
        XCTAssertEqual(emitCount, 0)
    }

    func testDuplicateDrawioDiagramPreservesPadFolderId() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aexus-dup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try DatabaseManager(databaseURL: dir.appendingPathComponent("test.sqlite"))
        let repo = DrawioRepository(database: db)
        let folder = try repo.createPadFolder(name: "Architecture")
        let source = try repo.createDiagram(title: "Flow A")
        try repo.moveDiagram(id: source.id, toPadFolder: folder.id)
        let copy = try repo.duplicateDiagram(id: source.id)
        XCTAssertEqual(copy.padFolderId, folder.id)
    }
}
