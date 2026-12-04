import XCTest
import AppKit
import SwiftUI
import AexusCore
@testable import AexusEditor

final class CommercialPolishM11EditorTests: XCTestCase {

    // MARK: - 1. WCAG Contrast Audit Across All 10 Curated TextColorPresets

    private func hexLuminance(_ hex: String) -> Double? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        func lin(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private func contrastRatio(_ l1: Double, _ l2: Double) -> Double {
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    func testAllEditorTextColorPresetsMeetCommercialContrastInLightAndDarkModes() throws {
        let lightPaperLum = try XCTUnwrap(hexLuminance("#FFFFFF"))
        let darkPaperLum = try XCTUnwrap(hexLuminance("#1D1D1F"))

        XCTAssertEqual(TextColorPreset.colorPresets.count, 10)
        for preset in TextColorPreset.colorPresets {
            let lHex = try XCTUnwrap(preset.lightHex, "Missing lightHex on \(preset.id)")
            let dHex = try XCTUnwrap(preset.darkHex, "Missing darkHex on \(preset.id)")
            let lLum = try XCTUnwrap(hexLuminance(lHex))
            let dLum = try XCTUnwrap(hexLuminance(dHex))

            let lightRatio = contrastRatio(lightPaperLum, lLum)
            let darkRatio = contrastRatio(dLum, darkPaperLum)

            XCTAssertGreaterThanOrEqual(
                lightRatio,
                3.8,
                "Preset \(preset.name) (\(lHex)) has insufficient contrast (\(lightRatio)) on Light Paper"
            )
            XCTAssertGreaterThanOrEqual(
                darkRatio,
                4.2,
                "Preset \(preset.name) (\(dHex)) has insufficient contrast (\(darkRatio)) on Dark Aqua"
            )

            // Case-insensitive lookup works for both lightHex and darkHex without '#'
            XCTAssertEqual(TextColorPreset.preset(matchingHex: lHex.lowercased())?.id, preset.id)
            XCTAssertEqual(TextColorPreset.preset(matchingHex: String(dHex.dropFirst()))?.id, preset.id)
        }
    }

    // MARK: - 2. Markdown Smart Input & Code-Block Isolation

    func testMarkdownSmartInputParagraphPrefixesAndInlineFormatting() {
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("#")?.style, .title)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("##")?.style, .heading)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("####")?.style, .subheading)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("- [x]")?.isChecked, true)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("[]")?.isChecked, false)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("--")?.style, .dashedList)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("12.")?.style, .numberedList)
        XCTAssertEqual(MarkdownSmartInput.matchParagraphPrefix("```rust")?.codeLanguage, "rust")

        // Inline markdown transforms **bold**, ==highlight==, and `code` cleanly
        let settings = AppSettings(defaultFontSize: 15)
        let para = RichParagraph(style: .body, runs: [TextRun(text: "Hello **商业级体验**")], alignment: .leading)
        let storage = NSTextStorage(attributedString: RichNoteConverter.toAttributedString(from: [para], settings: settings))
        let newCaret = MarkdownSmartInput.applyInlineMarkdown(
            in: storage,
            paragraphRange: NSRange(location: 0, length: storage.length),
            caretLocation: storage.length,
            settings: settings
        )
        XCTAssertNotNil(newCaret)
        let parsed = RichNoteConverter.toParagraphs(from: storage)
        XCTAssertEqual(parsed.first?.plainText, "Hello 商业级体验")
        XCTAssertTrue(parsed.first?.runs.contains(where: { $0.text == "商业级体验" && $0.isBold }) == true)

        // Monostyled code blocks must NEVER convert `**bold**` or `*ptr`
        let codePara = RichParagraph(style: .monostyled, runs: [TextRun(text: "let x = **raw**")], codeLanguage: "swift")
        let codeStorage = NSTextStorage(attributedString: RichNoteConverter.toAttributedString(from: [codePara], settings: settings))
        let ignoredCaret = MarkdownSmartInput.applyInlineMarkdown(
            in: codeStorage,
            paragraphRange: NSRange(location: 0, length: codeStorage.length),
            caretLocation: codeStorage.length,
            settings: settings
        )
        XCTAssertNil(ignoredCaret)
        XCTAssertEqual(codeStorage.string, "let x = **raw**")
    }

    // MARK: - 3. Slash Command Discovery & Large Document Round-Trip Speed

    func testSlashCommandCatalogAnd300ParagraphRoundTripPerformance() {
        XCTAssertEqual(SlashCommandItem.matching(query: "").count, SlashCommandItem.all.count)
        XCTAssertTrue(SlashCommandItem.matching(query: "drawio").contains(where: { $0.id == "drawio" }))
        XCTAssertTrue(SlashCommandItem.matching(query: "latex").contains(where: { $0.id == "latex" }))
        XCTAssertTrue(SlashCommandItem.matching(query: "kanban").contains(where: { $0.id == "board" }))

        let paragraphs: [RichParagraph] = (0..<300).map { idx in
            RichParagraph(
                style: idx % 10 == 0 ? .heading : (idx % 4 == 0 ? .checklist : .body),
                runs: [
                    TextRun(text: "Section \(idx): Smooth 120fps scrolling ", isBold: idx % 5 == 0),
                    TextRun(text: "E=mc^2", isInlineCode: idx % 7 == 0)
                ],
                isChecked: idx % 8 == 0,
                indentLevel: idx % 3
            )
        }

        let t0 = CFAbsoluteTimeGetCurrent()
        let attr = RichNoteConverter.toAttributedString(from: paragraphs, settings: AppSettings())
        let back = RichNoteConverter.toParagraphs(from: attr)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0

        XCTAssertEqual(back.count, 300)
        XCTAssertLessThan(elapsedMs, 250.0, "300-paragraph conversion must stay responsive (<250ms), got \(elapsedMs)ms")
    }

    // MARK: - 4. Sidebar Deletion Auto-Advance (Consecutive ⌘⌫)

    func testSidebarDeletionSelectionMiddleLastFolderAndConsecutiveDeletes() {
        // 1. Middle item -> advances to next item at same slot
        XCTAssertEqual(
            SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: ["a", "b", "c"],
                deleting: ["b"],
                anchorId: "b"
            ),
            "c"
        )

        // 2. Last item -> falls back to previous surviving item
        XCTAssertEqual(
            SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: ["a", "b", "c"],
                deleting: ["c"],
                anchorId: "c"
            ),
            "b"
        )

        // 3. Expanded folder with visible descendants -> skips subtree to next sibling
        XCTAssertEqual(
            SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: ["folder1", "child1", "child2", "noteAfter"],
                deleting: ["folder1", "child1", "child2"],
                anchorId: "folder1"
            ),
            "noteAfter"
        )

        // 4. Expanded folder at end of list -> steps back to item before folder
        XCTAssertEqual(
            SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: ["noteBefore", "folder1", "child1"],
                deleting: ["folder1", "child1"],
                anchorId: "folder1"
            ),
            "noteBefore"
        )

        // 5. Consecutive ⌘⌫ loop from index 1 empties list cleanly without getting stuck
        var items = ["n1", "n2", "n3", "n4"]
        var selected: String? = "n2"
        var visited: [String] = []
        while let current = selected {
            visited.append(current)
            let next = SidebarDeletionSelection.nextItemAfterDeleting(
                orderedIds: items,
                deleting: [current],
                anchorId: current
            )
            items.removeAll { $0 == current }
            selected = next
        }
        XCTAssertEqual(visited, ["n2", "n3", "n4", "n1"])
        XCTAssertTrue(items.isEmpty)
    }
}
