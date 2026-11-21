import XCTest
import SwiftUI
import CoreGraphics
import AexusCore
@testable import AexusEditor

final class MediaAndTableTests: XCTestCase {
    private var tempDir: URL!
    private var store: AttachmentStore!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusEditorMediaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = AttachmentStore(baseURL: tempDir)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - TableData Operations

    func testTableNormalizeAndCellReadWrite() {
        var table = TableData(rows: [["A"], ["B", "C", "D"]], hasHeaderRow: true)
        table.normalizeGrid()

        XCTAssertEqual(table.rowCount, 2)
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.rows[0], ["A", "", ""])
        XCTAssertEqual(table.cellValue(row: 1, column: 2), "D")
        XCTAssertEqual(table.cellValue(row: 99, column: 99), "")

        table.setCellValue("Updated", row: 2, column: 3)
        XCTAssertEqual(table.rowCount, 3)
        XCTAssertEqual(table.columnCount, 4)
        XCTAssertEqual(table.cellValue(row: 2, column: 3), "Updated")
    }

    func testTableInsertDeleteReorderDuplicateRows() {
        var table = TableData(
            rows: [
                ["Name", "Score"],
                ["Alice", "90"],
                ["Bob", "80"]
            ],
            hasHeaderRow: true
        )

        table.insertRow(at: 1, values: ["Zoe", "95"])
        XCTAssertEqual(table.rowCount, 4)
        XCTAssertEqual(table.rows[1], ["Zoe", "95"])

        XCTAssertTrue(table.moveRow(from: 3, to: 1))
        XCTAssertEqual(table.rows[1], ["Bob", "80"])

        XCTAssertTrue(table.duplicateRow(at: 1))
        XCTAssertEqual(table.rowCount, 5)
        XCTAssertEqual(table.rows[2], ["Bob", "80"])

        XCTAssertTrue(table.deleteRow(at: 2))
        XCTAssertEqual(table.rowCount, 4)

        // Never deletes the last remaining row
        var singleRow = TableData(rows: [["Only"]], hasHeaderRow: false)
        XCTAssertFalse(singleRow.deleteRow(at: 0))
        XCTAssertEqual(singleRow.rowCount, 1)
    }

    func testTableInsertDeleteReorderColumnsAndSort() {
        var table = TableData(
            rows: [
                ["Item", "Qty"],
                ["Banana", "10"],
                ["Apple", "2"],
                ["Cherry", "30"]
            ],
            hasHeaderRow: true,
            columnWidths: [140, 100]
        )

        table.insertColumn(at: 1, values: ["Note", "Yellow", "Red", "Dark"])
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.rows[0], ["Item", "Note", "Qty"])
        XCTAssertEqual(table.columnWidths?.count, 3)

        XCTAssertTrue(table.moveColumn(from: 2, to: 0))
        XCTAssertEqual(table.rows[0], ["Qty", "Item", "Note"])

        // Numeric ascending sort preserves header row
        table.sortByColumn(0, ascending: true)
        XCTAssertEqual(table.rows[0][0], "Qty")
        XCTAssertEqual(table.rows.dropFirst().map { $0[0] }, ["2", "10", "30"])

        // Descending lexical sort on Item column
        table.sortByColumn(1, ascending: false)
        XCTAssertEqual(table.rows.dropFirst().map { $0[1] }, ["Cherry", "Banana", "Apple"])

        XCTAssertTrue(table.deleteColumn(at: 2))
        XCTAssertEqual(table.columnCount, 2)

        // Never deletes the last remaining column
        var singleCol = TableData(rows: [["A"], ["B"]], hasHeaderRow: false)
        XCTAssertFalse(singleCol.deleteColumn(at: 0))
        XCTAssertEqual(singleCol.columnCount, 1)
    }

    func testTableTabNavigationMath() {
        let table = TableData(rows: [["1", "2"], ["3", "4"]], hasHeaderRow: true)

        XCTAssertEqual(
            table.nextCell(after: TableCellCoordinate(row: 0, column: 0), reverse: false),
            TableCellCoordinate(row: 0, column: 1)
        )
        XCTAssertEqual(
            table.nextCell(after: TableCellCoordinate(row: 0, column: 1), reverse: false),
            TableCellCoordinate(row: 1, column: 0)
        )
        XCTAssertNil(
            table.nextCell(after: TableCellCoordinate(row: 1, column: 1), reverse: false)
        )
        XCTAssertEqual(
            table.nextCell(after: TableCellCoordinate(row: 1, column: 0), reverse: true),
            TableCellCoordinate(row: 0, column: 1)
        )
        XCTAssertNil(
            table.nextCell(after: TableCellCoordinate(row: 0, column: 0), reverse: true)
        )
    }

    func testTableMarkdownCSVAndPlainTextExport() {
        let table = TableData(
            rows: [
                ["Feature", "Details"],
                ["Pipe | Test", "Line 1\nLine 2"],
                ["Quote \"CSV\"", "Alpha, Beta"]
            ],
            hasHeaderRow: true
        )

        let md = table.toMarkdown()
        let expectedMD = [
            "| Feature | Details |",
            "| --- | --- |",
            "| Pipe \\| Test | Line 1<br>Line 2 |",
            "| Quote \"CSV\" | Alpha, Beta |"
        ].joined(separator: "\n")
        XCTAssertEqual(md, expectedMD)

        let csv = table.toCSV()
        let expectedCSV = [
            "Feature,Details",
            "Pipe | Test,\"Line 1\nLine 2\"",
            "\"Quote \"\"CSV\"\"\",\"Alpha, Beta\""
        ].joined(separator: "\n")
        XCTAssertEqual(csv, expectedCSV)

        let plain = table.toConvertibleText()
        XCTAssertTrue(plain.contains("Feature\tDetails"))

        // Headerless table emits empty GFM header row so no data is promoted
        let noHeader = TableData(rows: [["X", "Y"]], hasHeaderRow: false)
        XCTAssertTrue(noHeader.toMarkdown().hasPrefix("|  |  |\n| --- | --- |\n| X | Y |"))
    }

    // MARK: - Sketch Rendering, Geometry & PNG Snapshot Export

    func testSketchColorPaletteAndDarkModeAdaptation() {
        XCTAssertEqual(SketchCanvasRenderer.palette.count, 8)

        let inkLight = SketchCanvasRenderer.resolvedRGBA(forHex: "#1C1C1E", isDarkMode: false)
        let inkDark = SketchCanvasRenderer.resolvedRGBA(forHex: "#1C1C1E", isDarkMode: true)
        XCTAssertLessThan(inkLight.red, 0.2)
        XCTAssertGreaterThan(inkDark.red, 0.9)

        let red = SketchCanvasRenderer.rgba(fromHex: "#FF3B30")
        XCTAssertEqual(red.red, 1.0, accuracy: 0.01)
        XCTAssertEqual(red.green, 59.0 / 255.0, accuracy: 0.01)
        XCTAssertEqual(red.blue, 48.0 / 255.0, accuracy: 0.01)
    }

    func testSketchStrokePathAndEraserHitTesting() {
        let horizontalStroke = SketchStroke(
            tool: .pen,
            colorHex: "#007AFF",
            lineWidth: 3.0,
            opacity: 1.0,
            points: [
                SketchPoint(x: 10, y: 50),
                SketchPoint(x: 60, y: 50),
                SketchPoint(x: 110, y: 50)
            ]
        )
        let farStroke = SketchStroke(
            tool: .marker,
            colorHex: "#FF3B30",
            lineWidth: 4.0,
            opacity: 0.85,
            points: [
                SketchPoint(x: 10, y: 200),
                SketchPoint(x: 100, y: 200)
            ]
        )

        let cgPath = SketchCanvasRenderer.buildCGPath(for: horizontalStroke.points)
        XCTAssertFalse(cgPath.isEmpty)

        XCTAssertTrue(SketchCanvasRenderer.strokeIntersects(horizontalStroke, at: CGPoint(x: 55, y: 54), eraserRadius: 10))
        XCTAssertFalse(SketchCanvasRenderer.strokeIntersects(farStroke, at: CGPoint(x: 55, y: 54), eraserRadius: 10))

        let remaining = SketchCanvasRenderer.eraseStrokes(
            [horizontalStroke, farStroke],
            at: CGPoint(x: 55, y: 52),
            eraserRadius: 10
        )
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.id, farStroke.id)
    }

    func testSketchRenderPNGAndSavePreviewSnapshot() throws {
        let noteId = UUID()
        var payload = SketchPayload(
            strokes: [
                SketchStroke(
                    tool: .pen,
                    colorHex: "#1C1C1E",
                    lineWidth: 3.0,
                    opacity: 1.0,
                    points: [SketchPoint(x: 20, y: 20), SketchPoint(x: 120, y: 80), SketchPoint(x: 240, y: 40)]
                ),
                SketchStroke(
                    tool: .highlighter,
                    colorHex: "#E5A900",
                    lineWidth: 12.0,
                    opacity: 0.35,
                    points: [SketchPoint(x: 40, y: 120), SketchPoint(x: 220, y: 120)]
                )
            ],
            paperStyle: .grid,
            previewAttachmentId: nil,
            canvasHeight: 260
        )

        // Verify raw PNG signature bytes (\x89PNG\r\n\x1a\n) for both light and dark modes
        let lightPNG = try XCTUnwrap(SketchCanvasRenderer.renderPNG(payload: payload, width: 400, scale: 2.0, isDarkMode: false))
        let darkPNG = try XCTUnwrap(SketchCanvasRenderer.renderPNG(payload: payload, width: 400, scale: 2.0, isDarkMode: true))
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        XCTAssertEqual(Array(lightPNG.prefix(8)), pngSignature)
        XCTAssertEqual(Array(darkPNG.prefix(8)), pngSignature)
        XCTAssertNotEqual(lightPNG, darkPNG)

        // Verify AttachmentStore persistence & stable previewAttachmentId reuse
        let firstAttachment = try SketchCanvasRenderer.savePreviewSnapshot(
            payload: &payload,
            noteId: noteId,
            attachmentStore: store,
            width: 400
        )
        XCTAssertEqual(firstAttachment.kind, .sketch)
        XCTAssertEqual(firstAttachment.mimeType, "image/png")
        XCTAssertEqual(payload.previewAttachmentId, firstAttachment.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: firstAttachment).path))

        let secondAttachment = try SketchCanvasRenderer.savePreviewSnapshot(
            payload: &payload,
            noteId: noteId,
            attachmentStore: store,
            width: 400
        )
        XCTAssertEqual(secondAttachment.id, firstAttachment.id)
    }

    // MARK: - Audio Formatting & Signal Helpers

    func testAudioFormattingDurationMeterAndRates() {
        XCTAssertEqual(AudioFormatting.formatDuration(-5), "00:00")
        XCTAssertEqual(AudioFormatting.formatDuration(0), "00:00")
        XCTAssertEqual(AudioFormatting.formatDuration(9.8), "00:09")
        XCTAssertEqual(AudioFormatting.formatDuration(75), "01:15")
        XCTAssertEqual(AudioFormatting.formatDuration(3661), "1:01:01")
        XCTAssertEqual(AudioFormatting.formatDuration(.nan), "00:00")

        let quiet = AudioFormatting.normalizedMeterLevel(decibels: -80)
        let mid = AudioFormatting.normalizedMeterLevel(decibels: -25)
        let loud = AudioFormatting.normalizedMeterLevel(decibels: 0)
        XCTAssertLessThan(quiet, mid)
        XCTAssertLessThan(mid, loud)
        XCTAssertEqual(loud, 1.0, accuracy: 0.001)

        XCTAssertEqual(AudioFormatting.nextPlaybackRate(after: 1.0), 1.5, accuracy: 0.001)
        XCTAssertEqual(AudioFormatting.nextPlaybackRate(after: 1.5), 2.0, accuracy: 0.001)
        XCTAssertEqual(AudioFormatting.nextPlaybackRate(after: 2.0), 1.0, accuracy: 0.001)

        XCTAssertEqual(AudioFormatting.formatPlaybackRate(1.0), "1x")
        XCTAssertEqual(AudioFormatting.formatPlaybackRate(1.5), "1.5x")
        XCTAssertEqual(AudioFormatting.formatPlaybackRate(2.0), "2x")

        let downsampled = AudioFormatting.resampleWaveform([0.2, 0.9, 0.3, 0.7, 0.1, 0.5], targetCount: 3)
        XCTAssertEqual(downsampled.count, 3)
        XCTAssertEqual(downsampled[0], 0.9, accuracy: 0.001)

        let padded = AudioFormatting.resampleWaveform([0.6], targetCount: 4)
        XCTAssertEqual(padded.count, 4)
        XCTAssertEqual(padded.last ?? 0, 0.6, accuracy: 0.001)
    }

    // MARK: - Attachment Locator & Web Bookmark Helpers

    func testAttachmentStoreLocatorResolutionAndFormatting() throws {
        let noteId = UUID()
        let saved = try store.saveData(
            Data("Hello PDF".utf8),
            noteId: noteId,
            filename: "Quarterly Report.pdf"
        )

        let resolved = try XCTUnwrap(
            AttachmentStoreLocator.resolve(attachmentId: saved.id, noteId: noteId, in: store)
        )
        XCTAssertEqual(resolved.attachmentId, saved.id)
        XCTAssertEqual(resolved.filename, "Quarterly Report.pdf")
        XCTAssertEqual(resolved.fileExtension, "pdf")
        XCTAssertEqual(resolved.kind, .pdf)
        XCTAssertEqual(resolved.byteSize, 9)

        XCTAssertNil(AttachmentStoreLocator.resolve(attachmentId: UUID(), noteId: noteId, in: store))

        XCTAssertEqual(AttachmentStoreLocator.inferKind(forFilename: "photo.HEIC"), .image)
        XCTAssertEqual(AttachmentStoreLocator.inferKind(forFilename: "sketch-abcd1234.png"), .sketch)
        XCTAssertEqual(AttachmentStoreLocator.inferKind(forFilename: "memo.m4a"), .audio)
        XCTAssertEqual(AttachmentStoreLocator.inferKind(forFilename: "archive.zip"), .file)

        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(0), "0 B")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(512), "512 B")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(1_500), "1.5 KB")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(2_400_000), "2.4 MB")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(1_250_000_000), "1.25 GB")

        XCTAssertEqual(AttachmentStoreLocator.formatPageCount(1), "1 page")
        XCTAssertEqual(AttachmentStoreLocator.formatPageCount(4), "4 pages")
    }

    func testWebBookmarkURLAndDisplayHelpers() {
        XCTAssertEqual(
            WebBookmarkHelpers.normalizedURL(from: "apple.com/notes")?.absoluteString,
            "https://apple.com/notes"
        )
        XCTAssertEqual(
            WebBookmarkHelpers.normalizedURL(from: "  https://www.swift.org/documentation/  ")?.absoluteString,
            "https://www.swift.org/documentation/"
        )
        XCTAssertNil(WebBookmarkHelpers.normalizedURL(from: "not a valid url"))

        XCTAssertEqual(WebBookmarkHelpers.displayDomain(from: "https://www.swift.org/docs"), "swift.org")
        XCTAssertEqual(WebBookmarkHelpers.displayTitle(title: "Swift Docs", url: "https://swift.org"), "Swift Docs")
        XCTAssertEqual(WebBookmarkHelpers.displayTitle(title: "   ", url: "https://www.apple.com"), "apple.com")
        XCTAssertEqual(WebBookmarkHelpers.compactURLDisplay(from: "https://www.apple.com/macos/"), "apple.com/macos")
    }

    // MARK: - Public View Initializer Contract Smoke Tests

    func testAllPublicViewInitializersCompileWithExactContracts() {
        let noteId = UUID()
        let attachmentId = UUID()

        var tableData = TableData()
        _ = TableEditorView(
            data: Binding(get: { tableData }, set: { tableData = $0 }),
            isReadOnly: false,
            onDeleteBlock: {},
            onConvertToText: { _ in }
        )

        var sketch = SketchPayload()
        _ = SketchCanvasView(
            sketch: Binding(get: { sketch }, set: { sketch = $0 }),
            noteId: noteId,
            attachmentStore: store,
            isReadOnly: false,
            onPreviewSaved: { _ in },
            onDeleteBlock: {}
        )

        var audioAttachmentId: UUID? = attachmentId
        var audioDuration: TimeInterval = 12
        var audioTranscript: String? = "Hello"
        _ = AudioRecorderView(
            noteId: noteId,
            attachmentId: Binding(get: { audioAttachmentId }, set: { audioAttachmentId = $0 }),
            duration: Binding(get: { audioDuration }, set: { audioDuration = $0 }),
            transcript: Binding(get: { audioTranscript }, set: { audioTranscript = $0 }),
            attachmentStore: store,
            isReadOnly: false,
            onRecordingSaved: { _ in },
            onDeleteBlock: {}
        )

        var displaySize: AttachmentDisplaySize = .large
        _ = AttachmentCardView(
            attachmentId: attachmentId,
            noteId: noteId,
            displaySize: Binding(get: { displaySize }, set: { displaySize = $0 }),
            attachmentStore: store,
            isReadOnly: false,
            onQuickLook: { _ in },
            onDeleteBlock: {}
        )

        _ = WebBookmarkCardView(
            url: "https://apple.com",
            title: "Apple",
            descriptionText: "Apple homepage",
            isReadOnly: false,
            onDeleteBlock: {}
        )

        // Also verify minimal default-argument call forms compile cleanly
        _ = TableEditorView(data: Binding(get: { tableData }, set: { tableData = $0 }))
        _ = SketchCanvasView(
            sketch: Binding(get: { sketch }, set: { sketch = $0 }),
            noteId: noteId,
            attachmentStore: store
        )
        _ = AudioRecorderView(
            noteId: noteId,
            attachmentId: Binding(get: { audioAttachmentId }, set: { audioAttachmentId = $0 }),
            duration: Binding(get: { audioDuration }, set: { audioDuration = $0 }),
            transcript: Binding(get: { audioTranscript }, set: { audioTranscript = $0 }),
            attachmentStore: store
        )
        _ = AttachmentCardView(
            attachmentId: attachmentId,
            noteId: noteId,
            displaySize: Binding(get: { displaySize }, set: { displaySize = $0 }),
            attachmentStore: store
        )
        _ = WebBookmarkCardView(url: "https://swift.org", title: nil, descriptionText: nil)
    }

    // MARK: - Additional Edge-Case Coverage

    func testTableEdgeCasesEmptyBoundsWidthsAndHeaderOnlyMarkdown() {
        var empty = TableData(rows: [], hasHeaderRow: true)
        empty.normalizeGrid()
        XCTAssertEqual(empty.rowCount, 2)
        XCTAssertEqual(empty.columnCount, 2)

        empty.insertRow(at: 99, values: ["A", "B", "Truncated"])
        XCTAssertEqual(empty.rows.last, ["A", "B"])
        XCTAssertFalse(empty.moveRow(from: 0, to: 0))
        XCTAssertFalse(empty.deleteRow(at: 99))
        XCTAssertNil(empty.nextCell(after: TableCellCoordinate(row: -1, column: 0)))
        XCTAssertNil(empty.nextCell(after: TableCellCoordinate(row: 99, column: 0)))

        var sized = TableData(rows: [["H1", "H2"]], hasHeaderRow: true, columnWidths: [100, 200])
        XCTAssertEqual(sized.toMarkdown(), "| H1 | H2 |\n| --- | --- |")
        sized.insertColumn(at: 0, values: ["H0"])
        XCTAssertEqual(sized.columnWidths?.count, 3)
        XCTAssertTrue(sized.moveColumn(from: 0, to: 2))
        XCTAssertEqual(sized.rows[0], ["H1", "H2", "H0"])
        XCTAssertTrue(sized.deleteColumn(at: 1))
        XCTAssertEqual(sized.columnWidths?.count, 2)
    }

    func testSketchGeometryAndColorEdgeCases() {
        XCTAssertTrue(SketchCanvasRenderer.buildCGPath(for: []).isEmpty)
        XCTAssertFalse(SketchCanvasRenderer.buildCGPath(for: [SketchPoint(x: 10, y: 10)]).isEmpty)
        XCTAssertFalse(SketchCanvasRenderer.buildCGPath(for: [SketchPoint(x: 0, y: 0), SketchPoint(x: 20, y: 20)]).isEmpty)

        // Degenerate zero-length segment distance
        let dist = SketchCanvasRenderer.distanceFromPoint(
            CGPoint(x: 3, y: 4),
            toSegmentStart: .zero,
            end: .zero
        )
        XCTAssertEqual(dist, 5.0, accuracy: 0.001)

        // Height clamping
        XCTAssertEqual(SketchCanvasRenderer.clampedHeight(10), SketchCanvasRenderer.minCanvasHeight)
        XCTAssertEqual(SketchCanvasRenderer.clampedHeight(2000), SketchCanvasRenderer.maxCanvasHeight)

        // 8-digit hex alpha & pure black dark-mode inversion
        let translucent = SketchCanvasRenderer.rgba(fromHex: "#FF000080")
        XCTAssertEqual(translucent.red, 1.0, accuracy: 0.01)
        XCTAssertEqual(translucent.alpha, 128.0 / 255.0, accuracy: 0.01)
        let darkBlack = SketchCanvasRenderer.resolvedRGBA(forHex: "#000000", isDarkMode: true)
        XCTAssertGreaterThan(darkBlack.red, 0.9)
    }

    func testAudioAndAttachmentAndBookmarkEdgeCases() {
        // Audio waveform edge cases
        XCTAssertTrue(AudioFormatting.resampleWaveform([0.5], targetCount: 0).isEmpty)
        XCTAssertEqual(AudioFormatting.resampleWaveform([], targetCount: 5).count, 5)
        let seed = UUID()
        XCTAssertEqual(
            AudioFormatting.placeholderWaveform(seed: seed, barCount: 16),
            AudioFormatting.placeholderWaveform(seed: seed, barCount: 16)
        )

        // Attachment originalFilename & byte-size boundaries
        let id = UUID()
        XCTAssertEqual(
            AttachmentStoreLocator.originalFilename(from: "\(id.uuidString)-notes.pdf", attachmentId: id),
            "notes.pdf"
        )
        XCTAssertEqual(
            AttachmentStoreLocator.originalFilename(from: id.uuidString, attachmentId: id),
            id.uuidString
        )
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(-10), "0 B")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(999), "999 B")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(1_000), "1.0 KB")
        XCTAssertEqual(AttachmentStoreLocator.formatByteSize(1_000_000), "1.0 MB")
        XCTAssertEqual(AttachmentStoreLocator.formatPageCount(0), "0 pages")

        // Bookmark URL normalization edge cases
        XCTAssertNil(WebBookmarkHelpers.normalizedURL(from: "https://"))
        XCTAssertNil(WebBookmarkHelpers.normalizedURL(from: "   "))
        XCTAssertNil(WebBookmarkHelpers.normalizedURL(from: "https://example.com/has\nnewline"))
        XCTAssertEqual(
            WebBookmarkHelpers.normalizedURL(from: "mailto:hello@example.com")?.scheme,
            "mailto"
        )
        XCTAssertEqual(
            WebBookmarkHelpers.compactURLDisplay(from: "http://www.example.com/docs/"),
            "example.com/docs"
        )
    }

    func testAudioBlockDisplayStateResolutionForNewRecordingPlaybackAndMissingFile() throws {
        let noteId = UUID()
        let placeholderAttachmentId = UUID()

        // Newly inserted audio block from NoteEditorView has a fresh UUID, duration == 0, and no file on disk yet.
        let resolvedMissing = AttachmentStoreLocator.resolve(
            attachmentId: placeholderAttachmentId,
            noteId: noteId,
            in: store
        )
        XCTAssertNil(resolvedMissing)
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(
                isRecording: false,
                attachmentId: placeholderAttachmentId,
                duration: 0,
                hasResolvedFile: resolvedMissing != nil
            ),
            .readyToRecord
        )

        // Nil attachmentId or non-positive/NaN duration without a file also resolves to readyToRecord.
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(isRecording: false, attachmentId: nil, duration: 0, hasResolvedFile: false),
            .readyToRecord
        )
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(isRecording: false, attachmentId: placeholderAttachmentId, duration: -1, hasResolvedFile: false),
            .readyToRecord
        )
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(isRecording: false, attachmentId: placeholderAttachmentId, duration: .nan, hasResolvedFile: false),
            .readyToRecord
        )

        // Recording that previously existed (duration > 0) with missing file on disk resolves to missingAudio.
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(
                isRecording: false,
                attachmentId: placeholderAttachmentId,
                duration: 14.5,
                hasResolvedFile: false
            ),
            .missingAudio
        )

        // Saved audio file present in AttachmentStore resolves to playback.
        let savedAudio = try store.saveData(
            Data("fake-m4a-bytes".utf8),
            noteId: noteId,
            filename: "Recording-Test.m4a",
            kind: .audio
        )
        let resolvedSaved = AttachmentStoreLocator.resolve(
            attachmentId: savedAudio.id,
            noteId: noteId,
            in: store
        )
        XCTAssertNotNil(resolvedSaved)
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(
                isRecording: false,
                attachmentId: savedAudio.id,
                duration: 8.2,
                hasResolvedFile: resolvedSaved != nil
            ),
            .playback
        )

        // Active recording always takes precedence.
        XCTAssertEqual(
            AudioFormatting.resolveDisplayState(
                isRecording: true,
                attachmentId: savedAudio.id,
                duration: 8.2,
                hasResolvedFile: true
            ),
            .recording
        )
    }
}
