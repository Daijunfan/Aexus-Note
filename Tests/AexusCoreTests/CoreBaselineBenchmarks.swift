import XCTest
import Foundation
import Darwin
@testable import AexusCore

/// Opt-in, fixed-workload measurements. Run serially in release with AEXUS_BENCH_REPORT_DIR.
/// These are observations, not machine-specific timing assertions.
final class CoreBaselineBenchmarks: XCTestCase {
    private func id(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", value + 1))!
    }

    func testCoreEngineBenchmark() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEXUS_BENCH_REPORT_DIR"] else {
            throw XCTSkip("Set AEXUS_BENCH_REPORT_DIR for opt-in release performance measurements")
        }
        let output = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let root = output.appendingPathComponent("core-fixture", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var metrics: [String: Any] = [:]
        func measure(_ name: String, repeats: Int = 7, _ work: () throws -> Void) rethrows {
            var samples: [Double] = []
            for _ in 0..<repeats {
                let start = DispatchTime.now().uptimeNanoseconds
                try autoreleasepool { try work() }
                samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            let sorted = samples.sorted()
            metrics[name] = ["samples_ms": samples, "median_ms": sorted[sorted.count / 2], "p99_ms": sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.99)) - 1)]]
        }
        try measure("database_fresh_open", repeats: 5) {
            let url = root.appendingPathComponent("fresh-\(UUID().uuidString).sqlite")
            let fresh = try DatabaseManager(databaseURL: url)
            XCTAssertEqual(try fresh.currentJournalMode(), "wal")
        }
        let db = try DatabaseManager(databaseURL: root.appendingPathComponent("engine.sqlite"))
        let repository = NoteRepository(database: db, attachmentStore: AttachmentStore(baseURL: root.appendingPathComponent("attachments")))
        let folder = try repository.defaultNotesFolder()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let body = (0..<24).map { "Paragraph \($0): architecture concurrency indexing and editor preservation #benchmark [[Reference]]." }.joined(separator: "\n")
        let doc = NoteDocument.fromPlainText("Benchmark document\n" + body)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let payload = try encoder.encode(doc)
        try measure("seed_notes_10000", repeats: 1) {
            try db.inTransaction { connection in
                for index in 0..<10_000 {
                    let title = "Benchmark \(index) token\(index % 100)"
                    try connection.run("INSERT INTO notes (id, folder_id, title, snippet, document_json, plain_text, created_at, updated_at, tags_json, is_pinned, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);", params: [.uuid(id(index)), .uuid(folder.id), .text(title), .text(String(body.prefix(160))), .blob(payload), .text(title + "\n" + body), .date(date), .date(date.addingTimeInterval(Double(index))), .text("[\"benchmark\"]"), .int(index % 17 == 0 ? 1 : 0), .int(Int64(index))])
                    try connection.run("INSERT INTO notes_fts (note_id, title, plain_text, tags, ocr_text) VALUES (?, ?, ?, ?, '');", params: [.uuid(id(index)), .text(title), .text(body), .text("benchmark")])
                }
            }
        }
        try measure("notes_full_load_10000", repeats: 5) {
            let notes = try repository.fetchAllNotes()
            XCTAssertEqual(notes.count, 10_000)
            XCTAssertEqual(notes.first?.id, id(9996))
            XCTAssertFalse(notes[0].document.segments.isEmpty)
        }
        try measure("notes_folder_filter_10000", repeats: 5) {
            XCTAssertEqual(try repository.fetchNotes(inFolder: folder.id).count, 10_000)
        }
        try measure("notes_graph_projection_10000", repeats: 7) {
            XCTAssertEqual(try repository.fetchNotesForGraph().count, 10_000)
        }
        let search = SearchEngine(repository: repository, database: db)
        try measure("fts_query_10000", repeats: 100) {
            let results = try search.search(query: "token42", limit: 100)
            XCTAssertEqual(results.count, 100)
        }
        final class Failures: @unchecked Sendable {
            let lock = NSLock()
            var messages: [String] = []
            func add(_ value: String) { lock.lock(); messages.append(value); lock.unlock() }
        }
        let failures = Failures()
        measure("fts_concurrent_8x20", repeats: 5) {
            DispatchQueue.concurrentPerform(iterations: 8) { worker in
                for index in 0..<20 {
                    do {
                        let result = try search.search(query: "token\((worker * 20 + index) % 100)", limit: 50)
                        if result.count != 50 { failures.add("Unexpected result count: \(result.count)") }
                    } catch { failures.add(String(describing: error)) }
                }
            }
        }
        XCTAssertTrue(failures.messages.isEmpty, failures.messages.joined(separator: "\n"))
        try measure("sqlite_transaction_1000_updates", repeats: 7) {
            try db.inTransaction { connection in
                for index in 0..<1000 {
                    try connection.run("UPDATE notes SET sort_order = ? WHERE id = ?;", params: [.int(Int64(index)), .uuid(id(index))])
                }
            }
        }
        try measure("repository_save_large_note", repeats: 30) {
            guard var note = try repository.fetchNote(id: id(0)) else { return XCTFail("Missing fixture") }
            note.document = doc
            _ = try repository.saveNote(note, duringEditing: true)
        }
        measure("parse_document_24_paragraphs", repeats: 50) {
            let result = LinkAndTagParser.analyze(document: doc)
            XCTAssertTrue(result.tags.contains("benchmark"))
        }
        let largeText = (0..<200).map { "Line \($0) #benchmark #tag\($0 % 10) [[Reference \($0 % 8)]] 42 + 7 =" }.joined(separator: "\n")
        measure("parse_tags_links_10000_characters", repeats: 100) {
            XCTAssertFalse(LinkAndTagParser.extractTags(from: largeText).isEmpty)
            XCTAssertFalse(LinkAndTagParser.extractNoteReferences(from: largeText).isEmpty)
        }
        let math = MathNotesEngine()
        let lines = (0..<200).map { "\($0) * 2 + 7 =" }
        measure("math_200_lines", repeats: 50) {
            XCTAssertEqual(math.evaluateLines(lines).count, 200)
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let report: [String: Any] = ["schema": 1, "configuration": "release", "note_count": 10_000, "document_bytes": payload.count, "process_peak_rss_bytes": usage.ru_maxrss, "metrics": metrics, "limitations": ["Database initialization is not GUI cold startup", "RSS is the XCTest process peak, not an isolated app working set", "These fixtures do not measure IME or live 120 Hz rendering"]]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("core.json"))
        print("AEXUS_BENCH_REPORT " + output.appendingPathComponent("core.json").path)
    }
}
