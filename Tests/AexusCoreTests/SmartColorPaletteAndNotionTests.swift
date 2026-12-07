import Foundation
import XCTest
@testable import AexusCore

final class SmartColorPaletteAndNotionTests: XCTestCase {
    private var suiteName: String!
    private var isolatedDefaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "com.aexus.tests.smartColorPalette.\(UUID().uuidString)"
        isolatedDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        isolatedDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        if let suiteName {
            isolatedDefaults?.removePersistentDomain(forName: suiteName)
        }
        isolatedDefaults = nil
        suiteName = nil
    }

    // MARK: - 1. SmartColorPaletteStore

    @MainActor
    func testSmartColorPaletteLoadsDefaultTextAndHighlightSwatches() {
        let store = SmartColorPaletteStore(userDefaults: isolatedDefaults, keyPrefix: "test.palette")

        XCTAssertEqual(store.swatches(for: .textColor), SmartColorPaletteStore.defaultTextSwatches)
        XCTAssertEqual(store.swatches(for: .highlight), SmartColorPaletteStore.defaultHighlightSwatches)
        XCTAssertEqual(
            store.orderedStripSwatches(for: .textColor).map(\.hex),
            SmartColorPaletteStore.defaultTextSwatches.prefix(store.maxVisibleStripCount).map(\.hex)
        )
        XCTAssertEqual(
            store.orderedStripSwatches(for: .highlight).map(\.hex),
            SmartColorPaletteStore.defaultHighlightSwatches.prefix(store.maxVisibleStripCount).map(\.hex)
        )
    }

    @MainActor
    func testRecordUsageLearnsCustomColorAndPromotesByFrecency() {
        let store = SmartColorPaletteStore(userDefaults: isolatedDefaults, keyPrefix: "test.palette")
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        // Learn a brand-new custom color (also verifies hex normalization)
        store.recordUsage(hex: "12ab34", name: "Forest Custom", for: .textColor, now: baseDate)

        let learned = store.swatches(for: .textColor).first(where: { $0.hex == "#12AB34" })
        XCTAssertNotNil(learned)
        XCTAssertEqual(learned?.isCustom, true)
        XCTAssertEqual(learned?.name, "Forest Custom")
        XCTAssertEqual(learned?.useCount, 1)

        // Newly used custom color should be promoted to the front over unused defaults
        let afterFirstUse = store.orderedStripSwatches(for: .textColor, now: baseDate)
        XCTAssertEqual(afterFirstUse.first?.hex, "#12AB34")

        // Use an existing default swatch more frequently & more recently; frecency should promote it above #12AB34
        let laterDate = baseDate.addingTimeInterval(3600)
        let frequentHex = SmartColorPaletteStore.defaultTextSwatches.last!.hex
        store.recordUsage(hex: frequentHex, for: .textColor, now: laterDate)
        store.recordUsage(hex: frequentHex, for: .textColor, now: laterDate.addingTimeInterval(10))
        store.recordUsage(hex: frequentHex, for: .textColor, now: laterDate.addingTimeInterval(20))

        let ordered = store.orderedStripSwatches(for: .textColor, now: laterDate.addingTimeInterval(30))
        XCTAssertEqual(ordered[0].hex, frequentHex)
        XCTAssertEqual(ordered[1].hex, "#12AB34")
    }

    @MainActor
    func testTogglePinAnchorsSwatchesAheadOfUnpinnedSwatches() {
        let store = SmartColorPaletteStore(userDefaults: isolatedDefaults, keyPrefix: "test.palette")
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        // Boost a highlight color heavily via frecency
        let hotHex = "#BFDBFE"
        for i in 0..<5 {
            store.recordUsage(hex: hotHex, for: .highlight, now: now.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(store.orderedStripSwatches(for: .highlight, now: now.addingTimeInterval(10)).first?.hex, hotHex)

        // Pin two unused colors; both must stay anchored ahead of the unpinned hot color
        let firstPin = "#E4E4E7"
        let secondPin = "#FECACA"
        XCTAssertTrue(store.togglePin(hex: firstPin, for: .highlight))
        XCTAssertTrue(store.togglePin(hex: secondPin, for: .highlight))

        let pinnedOrder = store.orderedStripSwatches(for: .highlight, now: now.addingTimeInterval(10))
        XCTAssertEqual(pinnedOrder[0].hex, firstPin)
        XCTAssertTrue(pinnedOrder[0].isPinned)
        XCTAssertEqual(pinnedOrder[1].hex, secondPin)
        XCTAssertTrue(pinnedOrder[1].isPinned)
        XCTAssertEqual(pinnedOrder[2].hex, hotHex)
        XCTAssertFalse(pinnedOrder[2].isPinned)

        // Unpinning returns it to unpinned ordering
        XCTAssertFalse(store.togglePin(hex: firstPin, for: .highlight))
        let afterUnpin = store.orderedStripSwatches(for: .highlight, now: now.addingTimeInterval(10))
        XCTAssertEqual(afterUnpin[0].hex, secondPin)
        XCTAssertEqual(afterUnpin[1].hex, hotHex)
    }

    @MainActor
    func testReorderPersistsExactManualOrderingAcrossReinitialization() {
        let keyPrefix = "test.palette.reorder"
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let store1 = SmartColorPaletteStore(userDefaults: isolatedDefaults, keyPrefix: keyPrefix)

        let initialHexes = store1.orderedStripSwatches(for: .textColor, now: now).map(\.hex)
        XCTAssertGreaterThanOrEqual(initialHexes.count, 5)

        // Move index 4 to index 1, then move index 0 to index 3
        let movedFirst = initialHexes[4]
        store1.reorder(sourceHex: movedFirst, toVisibleIndex: 1, for: .textColor, now: now)
        let movedSecond = store1.orderedStripSwatches(for: .textColor, now: now)[0].hex
        store1.reorder(sourceHex: movedSecond, toVisibleIndex: 3, for: .textColor, now: now)

        let expectedHexes = store1.orderedStripSwatches(for: .textColor, now: now).map(\.hex)
        XCTAssertEqual(expectedHexes[0], movedFirst)
        XCTAssertEqual(expectedHexes[3], movedSecond)
        XCTAssertNotEqual(expectedHexes, initialHexes)

        // Reinitialize a brand-new store pointing at the same isolated UserDefaults suite
        let store2 = SmartColorPaletteStore(userDefaults: isolatedDefaults, keyPrefix: keyPrefix)
        let reloadedHexes = store2.orderedStripSwatches(for: .textColor, now: now).map(\.hex)
        XCTAssertEqual(reloadedHexes, expectedHexes)
    }

    // MARK: - 2. PageBlock.simpleTable

    func testSimpleTableDefaultAndMutatedJSONPersistence() throws {
        // Default simpleTable values
        let defaultBlock = PageBlock.simpleTable()
        XCTAssertEqual(defaultBlock.type, .simpleTable)
        XCTAssertTrue(defaultBlock.tableHasHeaderRow)
        XCTAssertEqual(defaultBlock.tableRows.count, 3)
        XCTAssertEqual(defaultBlock.tableRows[0].count, 3)
        XCTAssertEqual(defaultBlock.tableRows[1], ["", "", ""])
        XCTAssertEqual(defaultBlock.tableRows[2], ["", "", ""])

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let defaultDecoded = try decoder.decode(PageBlock.self, from: encoder.encode(defaultBlock))
        XCTAssertEqual(defaultDecoded.type, .simpleTable)
        XCTAssertTrue(defaultDecoded.tableHasHeaderRow)
        XCTAssertEqual(defaultDecoded.tableRows, defaultBlock.tableRows)

        // Mutated tableRows & tableHasHeaderRow round-trip
        var mutated = PageBlock.simpleTable(rows: [
            ["Metric", "Q1", "Q2"],
            ["Latency", "12ms", "9ms"]
        ])
        mutated.tableHasHeaderRow = false
        mutated.tableRows.append(["Uptime", "99.9%", "99.99%"])

        let mutatedDecoded = try decoder.decode(PageBlock.self, from: encoder.encode(mutated))
        XCTAssertEqual(mutatedDecoded.type, .simpleTable)
        XCTAssertFalse(mutatedDecoded.tableHasHeaderRow)
        XCTAssertEqual(mutatedDecoded.tableRows, [
            ["Metric", "Q1", "Q2"],
            ["Latency", "12ms", "9ms"],
            ["Uptime", "99.9%", "99.99%"]
        ])
    }

    func testBlockPageToMarkdownEmitsValidGFMTable() {
        let tableBlock = PageBlock.simpleTable(rows: [
            ["Feature", "Status", "Owner"],
            ["Smart Palette", "Done", "Core"],
            ["Simple Table", "Shipped", "Editor"]
        ])
        let page = BlockPage(title: "Release Checklist", blocks: [tableBlock])

        let markdown = page.toMarkdown()
        let expected = """
        # Release Checklist

        | Feature | Status | Owner |
        | --- | --- | --- |
        | Smart Palette | Done | Core |
        | Simple Table | Shipped | Editor |
        """ + "\n"

        XCTAssertEqual(markdown, expected)
    }

    // MARK: - 3. TextRun.highlightHex

    func testTextRunHighlightHexCodableRoundTripAndBackwardCompatibility() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        // Codable round-trip preserving custom highlightHex
        let original = TextRun(
            text: "Highlighted snippet",
            isBold: true,
            highlight: .mint,
            highlightHex: "#12AB34",
            textColorHex: "#1D1D1F"
        )
        let encoded = try encoder.encode(original)
        let decoded = try decoder.decode(TextRun.self, from: encoded)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.text, "Highlighted snippet")
        XCTAssertTrue(decoded.isBold)
        XCTAssertEqual(decoded.highlight, .mint)
        XCTAssertEqual(decoded.highlightHex, "#12AB34")
        XCTAssertEqual(decoded.textColorHex, "#1D1D1F")

        // Backward-compatible decoding when highlightHex is absent from legacy JSON
        let legacyJSON = """
        {
            "id": "11111111-2222-3333-4444-555555555555",
            "text": "Legacy highlighted run",
            "isBold": false,
            "isItalic": true,
            "isUnderline": false,
            "isStrikethrough": false,
            "isInlineCode": false,
            "highlight": "pink",
            "fontSizeDelta": 0
        }
        """
        let legacyData = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let legacyRun = try decoder.decode(TextRun.self, from: legacyData)

        XCTAssertEqual(legacyRun.id, UUID(uuidString: "11111111-2222-3333-4444-555555555555"))
        XCTAssertEqual(legacyRun.text, "Legacy highlighted run")
        XCTAssertTrue(legacyRun.isItalic)
        XCTAssertEqual(legacyRun.highlight, .pink)
        XCTAssertNil(legacyRun.highlightHex)
    }
}
