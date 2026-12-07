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

        // Switch to English live (zero restart)
        L10n.setLanguage(.en)
        XCTAssertEqual(AexusLocalization.shared.language, .en)
        XCTAssertTrue(L10n.isEnglish)
        XCTAssertEqual(L10n.effectiveLanguageCode, "en")
        XCTAssertEqual(L10n.t("思维导图", "Mind Map"), "Mind Map")
        XCTAssertEqual(CrossLinkEntityKind.drawioDiagram.displayName, "Node Flow")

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

    // MARK: - 2. Node Flow -> Note Multi-Hop Return Stack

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
