import XCTest
import Foundation
import os
@testable import AexusCore

final class BilingualAndReturnStackTests: XCTestCase {

    // MARK: - 1. Bilingual Localization Engine (`AppLanguage`, `AexusLocalization`, `L10n`)

    @MainActor
    func testBilingualLiveSwitchingNotificationAndThreadSafety() async throws {
        let previousLang = L10n.currentLanguage
        defer { L10n.setLanguage(previousLang) }

        let notificationCodes = OSAllocatedUnfairLock(initialState: [String]())
        let token = NotificationCenter.default.addObserver(
            forName: .aexusLanguageDidChange,
            object: nil,
            queue: .main
        ) { note in
            if let code = note.userInfo?["languageCode"] as? String {
                notificationCodes.withLock { $0.append(code) }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        // Switch to Simplified Chinese
        L10n.setLanguage(.zhHans)
        XCTAssertEqual(AexusLocalization.shared.language, .zhHans)
        XCTAssertFalse(L10n.isEnglish)
        XCTAssertEqual(L10n.effectiveLanguageCode, "zh-Hans")
        XCTAssertEqual(L10n.t("思维导图", "Mind Map"), "思维导图")
        XCTAssertEqual(CrossLinkEntityKind.drawioDiagram.displayName, "节点流图")
        XCTAssertEqual(StudyDocumentFormat.web.displayName, "网页")

        // Switch to English live (zero restart)
        L10n.setLanguage(.en)
        XCTAssertEqual(AexusLocalization.shared.language, .en)
        XCTAssertTrue(L10n.isEnglish)
        XCTAssertEqual(L10n.effectiveLanguageCode, "en")
        XCTAssertEqual(L10n.t("思维导图", "Mind Map"), "Mind Map")
        XCTAssertEqual(CrossLinkEntityKind.drawioDiagram.displayName, "Node Flow")
        XCTAssertEqual(StudyDocumentFormat.web.displayName, "Web")

        // Verify background thread-safe reads without actor hop
        let bgResults = await withTaskGroup(of: String.self, returning: [String].self) { group in
            for _ in 0..<16 {
                group.addTask {
                    L10n.t("节点流图", "Node Flow")
                }
            }
            var out: [String] = []
            for await val in group { out.append(val) }
            return out
        }
        XCTAssertEqual(bgResults.count, 16)
        XCTAssertTrue(bgResults.allSatisfy { $0 == "Node Flow" })

        // Switch back to ZH and confirm notifications fired
        L10n.setLanguage(.zhHans)
        try await Task.sleep(nanoseconds: 50_000_000)
        let recordedCodes = notificationCodes.withLock { $0 }
        XCTAssertTrue(recordedCodes.contains("en"))
        XCTAssertTrue(recordedCodes.contains("zh-Hans"))
    }

    func testAppLanguageStorageParsingAndAppSettingsBackwardCompatCodable() throws {
        XCTAssertEqual(AppLanguage.fromStorageString("zh-Hans"), .zhHans)
        XCTAssertEqual(AppLanguage.fromStorageString("zh_CN"), .zhHans)
        XCTAssertEqual(AppLanguage.fromStorageString("en-US"), .en)
        XCTAssertEqual(AppLanguage.fromStorageString("english"), .en)
        XCTAssertEqual(AppLanguage.fromStorageString("system"), .system)
        XCTAssertEqual(AppLanguage.fromStorageString("unknown-xyz"), .system)

        // Legacy AppSettings JSON without `language` field must decode cleanly to `.system`
        let legacyJSON = """
        {
          "appearance": "light",
          "accentHex": "#F08705",
          "zoomScale": 1.0,
          "defaultNoteSort": "modifiedDescending"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.language, .system)

        // Round-trip explicit `.en`
        var updated = decoded
        updated.language = .en
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(roundTripped.language, .en)
    }

    // MARK: - 2. Super Reader Multi-Format Classification & SQLite Persistence

    func testSuperReaderAllDocumentFormatsClassificationAndPersistence() throws {
        // URL / extension classification across all 8 formats
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/paper.pdf")), .pdf)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/book.epub")), .epub)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/page.html")), .html)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/saved.webarchive")), .html)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(string: "https://developer.apple.com/swift/")!), .web)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/spec.md")), .markdown)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/code.swift")), .plainText)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/report.docx")), .richText)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/memo.rtf")), .richText)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/diagram.png")), .image)
        XCTAssertEqual(StudyDocumentFormat.from(url: URL(fileURLWithPath: "/tmp/photo.heic")), .image)

        // MIME type classification
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "application/pdf"), .pdf)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "application/epub+zip"), .epub)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "text/html; charset=utf-8"), .html)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "text/markdown"), .markdown)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"), .richText)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "application/json"), .plainText)
        XCTAssertEqual(StudyDocumentFormat.from(mimeType: "image/webp"), .image)

        // Legacy storage string `"text"` decodes to `.plainText`
        XCTAssertEqual(StudyDocumentFormat.fromStorageString("text"), .plainText)
        XCTAssertEqual(StudyDocumentFormat.text, .plainText)

        // SQLite persistence of `sourceURL` & `fileExtension`
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-superreader-core-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dbURL = tempDir.appendingPathComponent("study.sqlite")
        let db = try DatabaseManager(databaseURL: dbURL)
        let repo = StudyRepository(database: db)

        let created = try repo.createDocument(
            title: "Swift Concurrency Article",
            filePath: tempDir.appendingPathComponent("article.html").path,
            format: .web,
            pageCount: 1,
            sourceURL: "https://swift.org/documentation/concurrency/",
            fileExtension: "html"
        )
        XCTAssertEqual(created.format, .web)
        XCTAssertEqual(created.sourceURL, "https://swift.org/documentation/concurrency/")
        XCTAssertEqual(created.sourceDomain, "swift.org")
        XCTAssertEqual(created.resolvedFileExtension, "html")

        // Reopen DB from disk to confirm schema persistence
        let reopened = try DatabaseManager(databaseURL: dbURL)
        let reloadedRepo = StudyRepository(database: reopened)
        let fetched = try XCTUnwrap(try reloadedRepo.fetchDocument(id: created.id))
        XCTAssertEqual(fetched.format, .web)
        XCTAssertEqual(fetched.sourceURL, "https://swift.org/documentation/concurrency/")
        XCTAssertEqual(fetched.fileExtension, "html")
    }

    // MARK: - 3. Node Flow -> Note Multi-Hop Return Stack

    func testNavigationReturnStackMultiHopAndDirectDiagramReturn() {
        var stack = NavigationReturnStack(maxEntries: 16)
        let diagId = UUID()
        let noteA = UUID()
        let noteB = UUID()
        let deletedNote = UUID()

        let origin = DiagramReturnTarget(
            diagramId: diagId,
            diagramTitle: "分布式架构流图",
            cellId: "shape_gateway_01",
            shapeLabel: "API Gateway",
            pageId: "p1"
        )
        XCTAssertEqual(origin.displayLabel, "分布式架构流图 / API Gateway")

        stack.pushDiagram(origin)
        XCTAssertEqual(stack.count, 1)
        XCTAssertEqual(stack.activeDiagramTarget, origin)
        XCTAssertEqual(stack.hopsSinceDiagram, 0)

        // Simulate user jumping further Note A -> Deleted Note -> Note B
        stack.pushNote(noteId: noteA, title: "API Gateway Spec")
        stack.pushNote(noteId: deletedNote, title: "Temporary Scratch")
        stack.pushNote(noteId: noteB, title: "Rate Limiter")
        XCTAssertEqual(stack.hopsSinceDiagram, 3)
        XCTAssertEqual(stack.activeDiagramTarget, origin)

        // Pop valid skips deleted note cleanly
        let validIds: Set<UUID> = [noteA, noteB]
        XCTAssertEqual(stack.popValid(validNoteIds: validIds), .note(noteId: noteB, title: "Rate Limiter"))
        XCTAssertEqual(stack.popValid(validNoteIds: validIds), .note(noteId: noteA, title: "API Gateway Spec"))
        XCTAssertEqual(stack.popValid(validNoteIds: validIds), .diagram(origin))
        XCTAssertTrue(stack.isEmpty)

        // Direct return to nearest diagram skips all intermediate note hops
        stack.pushDiagram(origin)
        stack.pushNote(noteId: noteA, title: "Hop 1")
        stack.pushNote(noteId: noteB, title: "Hop 2")
        XCTAssertEqual(stack.popToNearestDiagram(), origin)
        XCTAssertTrue(stack.isEmpty)
    }
}
