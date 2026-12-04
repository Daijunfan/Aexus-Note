import XCTest
import Foundation
import AppKit
import AexusCore
import AexusEditor

/// Manager-only paired capture. No first-Undo text is presumed correct.
@MainActor
final class InlineConversionUndoBaselineProbeTests: XCTestCase {
    @MainActor
    private final class UndoDelegate: NSObject, NSTextViewDelegate {
        let manager = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    func testCaptureBaselineCompatibleInlineUndo() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEXUS_UNDO_PROBE_REPORT_DIR"],
              directory.hasPrefix("/") else {
            throw XCTSkip("Set an isolated absolute AEXUS_UNDO_PROBE_REPORT_DIR.")
        }
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        XCTAssertEqual(NSApplication.shared.activationPolicy(), .prohibited)
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let examples: [(name: String, initial: String, closing: String, converted: String)] = [
            ("bold", "**bold*", "*", "bold"),
            ("latex", "$x^2", "$", "\u{FFFC}")
        ]
        var records: [[String: Any]] = []
        for explicitOuterGroup in [true, false] {
            for example in examples {
                var settings = AppSettings()
                settings.enableMarkdownShortcuts = true
                settings.enableMathNotes = false
                let paragraphID = UUID(uuidString: "00000000-0000-0000-0000-000000000041")!
                let view = AppleNotesTextView.makeTextKit1TextView(
                    frame: NSRect(x: 0, y: 0, width: 720, height: 320)
                )
                view.isEditable = true
                view.loadParagraphs([
                    RichParagraph(id: paragraphID, style: .body, runs: [TextRun(text: example.initial)])
                ], settings: settings, resetSelection: true)
                let storage = try XCTUnwrap(view.textStorage)
                view.setSelectedRange(NSRange(location: storage.length, length: 0))
                let delegate = UndoDelegate()
                let manager = delegate.manager
                var phases: [[String: Any]] = []
                var operationComplete = false

                withExtendedLifetime(delegate) {
                    view.delegate = delegate
                    defer { view.delegate = nil }
                    manager.groupsByEvent = true
                    phases.append(capture("before_group", view, manager))
                    if explicitOuterGroup {
                        // Exact grouping setup from the failing new test.
                        manager.beginUndoGrouping()
                        phases.append(capture("after_explicit_begin", view, manager))
                    }
                    view.insertText(example.closing, replacementRange: view.selectedRange())
                    phases.append(capture("after_insert_and_conversion", view, manager))
                    XCTAssertEqual(view.string, example.converted)
                    if explicitOuterGroup {
                        manager.endUndoGrouping()
                        phases.append(capture("after_explicit_end", view, manager))
                    } else {
                        // Separate diagnostic control: let the actual automatic group close.
                        let deadline = Date().addingTimeInterval(1)
                        while manager.groupingLevel > 0 && Date() < deadline {
                            _ = RunLoop.current.run(mode: .default,
                                before: min(deadline, Date().addingTimeInterval(0.005)))
                        }
                        phases.append(capture("after_automatic_boundary", view, manager))
                        guard manager.groupingLevel == 0 else { return }
                    }
                    guard manager.canUndo else { return }
                    view.undo(nil)
                    phases.append(capture("after_first_undo", view, manager))
                    guard manager.canRedo else { return }
                    view.redo(nil)
                    phases.append(capture("after_first_redo", view, manager))
                    operationComplete = true
                }
                records.append([
                    "syntax": example.name,
                    "grouping": explicitOuterGroup ? "exact_new_test_manual_outer" : "automatic_event_boundary",
                    "initial": example.initial, "typed_closing": example.closing,
                    "operation_complete": operationComplete, "phases": phases
                ])
            }
        }
        let report: [String: Any] = [
            "schema": "aexus.inline-undo-baseline-probe.v1",
            "cases": records,
            "scope": "Public APIs only; exact new-test grouping plus a separate automatic-group control.",
            "limitations": [
                "Capture success alone does not prove compatibility; compare original/current reports.",
                "No physical keyboard event, visible window, or system IME behavior is claimed.",
                "An automatic-boundary control that does not close within one second is incomplete evidence."
            ]
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("inline-undo.json"), options: .atomic)
    }

    private func capture(_ phase: String, _ view: AppleNotesTextView, _ manager: UndoManager) -> [String: Any] {
        let paragraphs = view.currentParagraphs()
        let selection = view.selectedRange()
        let runs = paragraphs.flatMap(\.runs)
        return [
            "phase": phase, "text": view.string,
            "selection_location": selection.location, "selection_length": selection.length,
            "grouping_level": manager.groupingLevel,
            "can_undo": manager.canUndo, "can_redo": manager.canRedo,
            "paragraph_ids": paragraphs.map { $0.id.uuidString },
            "model_plaintext": paragraphs.map(\.plainText).joined(separator: "\n"),
            "has_bold_run": runs.contains { $0.isBold },
            "latex_expressions": runs.compactMap(\.latexExpression)
        ]
    }
}
