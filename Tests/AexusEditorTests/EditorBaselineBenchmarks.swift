import AppKit
import Foundation
import XCTest
import AexusCore
@testable import AexusEditor

final class EditorBaselineBenchmarks: XCTestCase {
    @MainActor
    func testEditorBaselineBenchmarks() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEXUS_BENCH_REPORT_DIR"],
              !directory.isEmpty else {
            throw XCTSkip("Set AEXUS_BENCH_REPORT_DIR to run editor benchmarks.")
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        XCTAssertEqual(NSApplication.shared.activationPolicy(), .prohibited)
        let paragraphs: [RichParagraph] = try (0..<100).map { index in
            let id = try XCTUnwrap(UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1)))
            let prefix = String(format: "Paragraph %03d: ", index)
            let length = index == 99 ? 100 : 99
            return RichParagraph(id: id, style: .body, runs: [TextRun(text: prefix + String(repeating: "a", count: length - prefix.utf16.count))])
        }
        let originalText = paragraphs.map(\.plainText).joined(separator: "\n")
        XCTAssertEqual(originalText.utf16.count, 10_000)
        let settings = AppSettings()
        let viewport = NSRect(x: 0, y: 0, width: 640, height: 800)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: viewport)
        window.contentView = host
        XCTAssertFalse(window.isVisible)
        let probe = EditorBaselineDelegate()
        var currentView: AppleNotesTextView?
        defer {
            currentView?.flushPendingDocumentChange()
            currentView?.delegate = nil
            currentView?.onParagraphsChange = nil
            window.contentView = nil
            window.close()
        }
        var loadSamples: [Double] = []
        for _ in 0..<10 {
            currentView?.delegate = nil
            currentView?.onParagraphsChange = nil
            currentView?.removeFromSuperview()
            let view = AppleNotesTextView.makeTextKit1TextView(frame: viewport)
            view.isEditable = true
            view.isSelectable = true
            view.delegate = probe
            view.onParagraphsChange = { [weak probe] updated in probe?.lastEmittedParagraphs = updated }
            host.addSubview(view)
            currentView = view
            let layout = try XCTUnwrap(view.layoutManager)
            let container = try XCTUnwrap(view.textContainer)
            let start = DispatchTime.now().uptimeNanoseconds
            view.loadParagraphs(paragraphs, settings: settings, resetSelection: true)
            layout.ensureLayout(for: container)
            loadSamples.append(Self.elapsed(since: start))
            XCTAssertEqual(view.string, originalText)
            XCTAssertTrue(try Self.semanticData(view.currentParagraphs()) == Self.semanticData(paragraphs), "Loaded paragraph semantics must match; converter intentionally regenerates TextRun IDs")
            XCTAssertGreaterThan(layout.usedRect(for: container).height, 0)
            XCTAssertFalse(window.isVisible)
        }
        let editor = try XCTUnwrap(currentView)
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        editor.setSelectedRange(NSRange(location: originalText.utf16.count, length: 0))
        probe.textChangeCount = 0
        probe.lastEmittedParagraphs = []
        var insertionSamples: [Double] = []
        for _ in 0..<100 {
            let start = DispatchTime.now().uptimeNanoseconds
            editor.insertText("x", replacementRange: editor.selectedRange())
            layout.ensureLayout(for: container)
            insertionSamples.append(Self.elapsed(since: start))
        }
        let flushStart = DispatchTime.now().uptimeNanoseconds
        editor.flushPendingDocumentChange()
        let flushMilliseconds = Self.elapsed(since: flushStart)
        let expectedText = originalText + String(repeating: "x", count: 100)
        let finalParagraphs = editor.currentParagraphs()
        XCTAssertEqual(probe.textChangeCount, 100)
        XCTAssertEqual(editor.string, expectedText)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 10_100, length: 0))
        XCTAssertEqual(finalParagraphs.count, 100)
        XCTAssertEqual(finalParagraphs.map(\.id), paragraphs.map(\.id))
        XCTAssertEqual(finalParagraphs.map(\.style), paragraphs.map(\.style))
        XCTAssertEqual(finalParagraphs.map(\.plainText).joined(separator: "\n"), expectedText)
        XCTAssertEqual(probe.lastEmittedParagraphs.map(\.plainText).joined(separator: "\n"), expectedText)
        XCTAssertFalse(window.isVisible)
        var roundTripSamples: [Double] = []
        for _ in 0..<20 {
            let start = DispatchTime.now().uptimeNanoseconds
            let attributed = RichNoteConverter.toAttributedString(from: paragraphs, settings: settings)
            let restored = RichNoteConverter.toParagraphs(from: attributed)
            roundTripSamples.append(Self.elapsed(since: start))
            XCTAssertEqual(attributed.string, originalText)
            XCTAssertTrue(try Self.semanticData(restored) == Self.semanticData(paragraphs), "Roundtrip must preserve all paragraph/run semantics except regenerated TextRun IDs")
        }
        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        let report: [String: Any] = [
            "schema": "aexus.editor-benchmark.v1",
            "generated_at": ISO8601DateFormatter().string(from: Date()),
            "build_configuration": configuration,
            "fixture": ["paragraph_count": 100, "initial_utf16_count": 10_000, "final_utf16_count": 10_100, "insertions": 100, "insertion_position": "end", "viewport_width_points": 640, "viewport_height_points": 800, "window_attached": true, "window_visible": window.isVisible, "default_editor_settings": true],
            "methodology": ["load": "Ten fresh text views in one process; loadParagraphs + ensureLayout", "typing": "100 insertText calls with production delegate hooks + ensureLayout", "flush": "Explicit final coalesced document emission, timed separately", "quantile": "Nearest-rank p99; median averages middle pair", "scope": "Native TextKit pipeline, excludes SwiftUI, disk save and GPU presentation"],
            "metrics": ["fresh_view_load_layout": Self.summary(loadSamples), "single_character_insert_layout": Self.summary(insertionSamples), "coalesced_document_flush": Self.summary([flushMilliseconds]), "rich_converter_roundtrip": Self.summary(roundTripSamples)],
            "correctness": ["native_text_change_callbacks": probe.textChangeCount, "final_text_matches": editor.string == expectedText, "final_paragraph_count": finalParagraphs.count, "paragraph_ids_preserved": finalParagraphs.map(\.id) == paragraphs.map(\.id), "emitted_text_matches": probe.lastEmittedParagraphs.map(\.plainText).joined(separator: "\n") == expectedText]
        ]
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("editor_baseline.json"), options: .atomic)
    }
    private static func semanticData(_ paragraphs: [RichParagraph]) throws -> Data {
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(paragraphs)) as? [[String: Any]])
        for index in objects.indices {
            if var runs = objects[index]["runs"] as? [[String: Any]] {
                for run in runs.indices { runs[run].removeValue(forKey: "id") }
                objects[index]["runs"] = runs
            }
        }
        return try JSONSerialization.data(withJSONObject: objects, options: [.sortedKeys])
    }
    private static func elapsed(since start: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000 }
    private static func summary(_ samples: [Double]) -> [String: Any] {
        let sorted = samples.sorted(), count = samples.count
        let median = count.isMultiple(of: 2) ? (sorted[count / 2 - 1] + sorted[count / 2]) / 2 : sorted[count / 2]
        return ["sample_count": count, "samples_ms": samples, "first_ms": samples[0], "median_ms": median, "p99_ms": sorted[min(count - 1, max(0, Int(ceil(Double(count) * 0.99)) - 1))], "max_ms": sorted[count - 1]]
    }
}

@MainActor
private final class EditorBaselineDelegate: NSObject, NSTextViewDelegate {
    var textChangeCount = 0
    var lastEmittedParagraphs: [RichParagraph] = []
    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? AppleNotesTextView else { return }
        textChangeCount += 1
        view.handleTextDidChange()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        (notification.object as? AppleNotesTextView)?.handleSelectionDidChange()
    }
}
