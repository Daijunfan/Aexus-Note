import XCTest
#if canImport(AppKit)
import AppKit
#endif
@testable import AexusCore

final class EdgeCaseAndAuditTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var crypto: NoteCryptoService!
    private var repo: NoteRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusCoreAuditTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("audit.sqlite"))
        store = AttachmentStore(baseURL: tempDir)
        crypto = NoteCryptoService(database: db, keychainService: "com.aexus.notes.audit.\(UUID().uuidString)")
        repo = NoteRepository(database: db, attachmentStore: store, cryptoService: crypto)
    }

    override func tearDownWithError() throws {
        repo = nil
        crypto = nil
        db = nil
        store = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - 1. Unicode / CJK / Emoji FTS5 & Tag Parsing

    func testUnicodeCJKEmojiParsingAndSearch() throws {
        let text = """
        # Title Heading
        ## Sub Heading
        ### Third Heading
        Palette: #FFF #000 #E5A900 #a1b2c3 #AABBCCDD #ffffff
        URLs: https://aexus.app/docs/#anchor http://localhost:8080/path#top
        Tags at boundaries: (#work/swift) [#中文标签] "#日本語" #项目-2026/核心
        Emoji launch 🚀✨
        """
        let tags = LinkAndTagParser.extractTags(from: text)
        XCTAssertEqual(tags, ["work/swift", "中文标签", "日本語", "项目-2026/核心"])

        // Tag at start of paragraph (index 0) rename & delete
        let startTagNote = try repo.createNote(document: .fromPlainText("#leadingTag\nBody with #leadingTag and #中文标签"))
        XCTAssertEqual(Set(startTagNote.tags), Set(["leadingTag", "中文标签"]))
        let renamed = try repo.renameTag(from: "leadingTag", to: "renamedStart")
        XCTAssertEqual(renamed, 1)
        let afterRename = try repo.fetchNote(id: startTagNote.id)
        XCTAssertTrue(afterRename?.tags.contains("renamedStart") == true)
        XCTAssertFalse(afterRename?.tags.contains("leadingTag") == true)

        // CJK & Emoji notes
        let cjkNote = try repo.createNote(document: .fromPlainText("产品架构设计\n这是深度中文全文搜索测试笔记 🚀 #中文标签 #work/swift"))
        _ = try repo.createNote(document: .fromPlainText("English Note\nOrdinary text without emoji"))

        let engine = SearchEngine(repository: repo, database: db)
        let cjkFull = try engine.search(query: "产品架构")
        XCTAssertEqual(cjkFull.map(\.id), [cjkNote.id])

        // Mid-string CJK substring search (unicode61 alone does not split Chinese words)
        let cjkMid = try engine.search(query: "全文搜索")
        XCTAssertEqual(cjkMid.map(\.id), [cjkNote.id])

        // Pure emoji search must return only notes containing that emoji (never all notes!)
        let emojiResults = try engine.search(query: "🚀")
        XCTAssertEqual(emojiResults.map(\.id), [cjkNote.id])

        // Missing emoji returns empty, not all notes
        let missingEmoji = try engine.search(query: "🦄")
        XCTAssertTrue(missingEmoji.isEmpty)
    }

    // MARK: - 2. FTS5 Special Character & Injection Resilience

    func testFTS5SpecialCharacterQueryResilience() throws {
        let note = try repo.createNote(document: .fromPlainText("SQLite & FTS5 Guide\nQuotes \"safe\" AND OR NOT (parens) a-b/c*d"))
        let engine = SearchEngine(repository: repo, database: db)

        let adversarialQueries = [
            "",
            "   \t\n  ",
            "\"\"",
            "\"unterminated quote",
            "foo\"bar",
            "*",
            "***",
            "-",
            "---",
            "()",
            "(((",
            ")))",
            "AND",
            "OR",
            "NOT",
            "NEAR/3",
            "title:foo",
            "^boost",
            "'; DROP TABLE notes; --",
            "\" OR 1=1 --",
            "a-b/c*d",
            "SQLite AND NOT"
        ]

        for query in adversarialQueries {
            XCTAssertNoThrow(try engine.search(query: query), "Query must not throw: \(query)")
        }

        // Pure punctuation not present in notes must NOT leak all notes.
        XCTAssertTrue(try engine.search(query: ")))***(((").isEmpty)
        // Normal word match still succeeds after adversarial queries (table intact).
        XCTAssertEqual(try engine.search(query: "SQLite").map(\.id), [note.id])
    }

    // MARK: - 3. 150-Note Bulk Persistence + FTS5 + SmartFolder Benchmark

    func testBulk150NotesPersistenceFTS5AndSmartFolderBenchmark() throws {
        let workFolder = try repo.createFolder(name: "BulkWork")
        let personalFolder = try repo.createFolder(name: "BulkPersonal")

        let start = Date()
        for i in 1...150 {
            let isWork = i % 3 == 0
            let hasOpenTask = i % 5 == 0
            let folderId = isWork ? workFolder.id : personalFolder.id
            let tag = isWork ? "#work/sprint" : "#personal"
            let keyword = i % 10 == 0 ? "BenchmarkNeedleToken" : "StandardContent"
            var paragraphs: [RichParagraph] = [
                RichParagraph(style: .title, runs: [TextRun(text: "Bulk Note \(i)")]),
                RichParagraph(style: .body, runs: [TextRun(text: "\(keyword) item #\(i) \(tag)")])
            ]
            if hasOpenTask {
                paragraphs.append(RichParagraph(style: .checklist, runs: [TextRun(text: "Action \(i)")], isChecked: false))
            }
            let doc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: paragraphs)])
            _ = try repo.createNote(inFolder: folderId, document: doc, isPinned: i <= 5)
        }
        let insertDuration = Date().timeIntervalSince(start)
        XCTAssertLessThan(insertDuration, 10.0, "150-note bulk insert should complete rapidly")

        let allNotes = try repo.fetchAllNotes()
        XCTAssertEqual(allNotes.count, 150)

        let searchStart = Date()
        let engine = SearchEngine(repository: repo, database: db)
        let ftsMatches = try engine.search(query: "BenchmarkNeedleToken", limit: 200)
        XCTAssertEqual(ftsMatches.count, 15) // multiples of 10 in 1...150
        XCTAssertLessThan(Date().timeIntervalSince(searchStart), 2.0)

        let smartFolder = SmartFolder(
            name: "Work Open Checklists",
            matchMode: .all,
            rules: [.tag("work"), .checklist(.hasUnchecked), .inFolder(workFolder.id)]
        )
        let smartMatches = SmartFolderEvaluator.evaluate(smartFolder, notes: allNotes, attachments: [])
        XCTAssertEqual(smartMatches.count, 10) // multiples of 15 in 1...150
    }

    // MARK: - 4. Deeply Nested Folder Reparenting & Cycle Detection

    func testDeeplyNestedFolderReparentingAndCycleDetection() throws {
        var chain: [Folder] = []
        var parentId: UUID? = nil
        for level in 1...6 {
            let folder = try repo.createFolder(name: "Level-\(level)", parentId: parentId)
            chain.append(folder)
            parentId = folder.id
        }

        // Self-cycle
        XCTAssertThrowsError(try repo.moveFolder(id: chain[0].id, newParentId: chain[0].id))
        // Direct child cycle
        XCTAssertThrowsError(try repo.moveFolder(id: chain[0].id, newParentId: chain[1].id))
        // Deep descendant cycle (level 1 -> under level 6)
        XCTAssertThrowsError(try repo.moveFolder(id: chain[0].id, newParentId: chain[5].id))
        // Mid-chain cycle (level 3 -> under level 6)
        XCTAssertThrowsError(try repo.moveFolder(id: chain[2].id, newParentId: chain[5].id))

        // Valid reparenting: move level 5 under level 2
        try repo.moveFolder(id: chain[4].id, newParentId: chain[1].id)
        XCTAssertEqual(try repo.fetchFolder(id: chain[4].id)?.parentId, chain[1].id)
        // Level 6 still under level 5
        XCTAssertEqual(try repo.fetchFolder(id: chain[5].id)?.parentId, chain[4].id)

        // Valid reparenting to root (nil)
        try repo.moveFolder(id: chain[4].id, newParentId: nil)
        XCTAssertNil(try repo.fetchFolder(id: chain[4].id)?.parentId)

        // Deleting a middle folder re-parents its direct child upward without orphaning
        try repo.deleteFolder(id: chain[1].id)
        XCTAssertEqual(try repo.fetchFolder(id: chain[2].id)?.parentId, chain[0].id)
    }

    // MARK: - 5. CryptoKit Tampering, Password Rotation & Zero-Leak Privacy

    func testCryptoTamperingPasswordRotationAndZeroLeak() throws {
        try crypto.setMasterPassword("InitialPass#1", hint: "First")

        let secretA = "TopSecretAlphaToken777"
        let secretB = "TopSecretBetaToken888"
        let noteA = try repo.createNote(document: .fromPlainText("Vault A\n\(secretA) #classified"))
        let noteB = try repo.createNote(document: .fromPlainText("Vault B\n\(secretB) #classified"))

        let lockedA = try repo.lockNote(id: noteA.id, password: "InitialPass#1")
        _ = try repo.lockNote(id: noteB.id, password: "InitialPass#1")

        // Verify tampered ciphertext & truncated payload fail decryption
        let rawPayload = try db.perform { conn in
            try conn.queryOne("SELECT encrypted_payload FROM notes WHERE id = ?;", params: [.uuid(noteA.id)]) { $0.blob(0) } ?? nil
        }
        let validPayload = try XCTUnwrap(rawPayload)
        XCTAssertGreaterThan(validPayload.count, 32)

        // Flip salt byte, nonce byte, ciphertext byte, and tag byte
        for offset in [0, 16, validPayload.count / 2, validPayload.count - 1] {
            var tampered = validPayload
            tampered[offset] ^= 0xFF
            XCTAssertThrowsError(try crypto.decrypt(payload: tampered, password: "InitialPass#1"))
        }
        // Truncated payload
        XCTAssertThrowsError(try crypto.decrypt(payload: validPayload.prefix(10), password: "InitialPass#1"))

        // Metadata-only save on locked note must NEVER write plaintext or re-index FTS
        var pinnedLocked = lockedA
        pinnedLocked.isPinned = true
        pinnedLocked.plainText = "LEAKED_ATTEMPT"
        pinnedLocked.snippet = "LEAKED_SNIPPET"
        _ = try repo.saveNote(pinnedLocked)

        let engine = SearchEngine(repository: repo, database: db)
        XCTAssertTrue(try engine.search(query: "LEAKED_ATTEMPT").isEmpty)
        XCTAssertTrue(try engine.search(query: secretA).isEmpty)
        XCTAssertTrue(try engine.search(query: secretB).isEmpty)
        XCTAssertTrue(try engine.search(query: "classified").isEmpty)

        // Rotate master password and re-encrypt all locked notes
        XCTAssertThrowsError(try repo.changeMasterPasswordAndReencryptLockedNotes(old: "WrongOld", new: "RotatedPass#2"))
        try repo.changeMasterPasswordAndReencryptLockedNotes(old: "InitialPass#1", new: "RotatedPass#2", hint: "Second")
        XCTAssertEqual(crypto.passwordHint(), "Second")
        XCTAssertTrue(crypto.verifyMasterPassword("RotatedPass#2"))
        XCTAssertFalse(crypto.verifyMasterPassword("InitialPass#1"))

        // Old password must fail; new password decrypts both locked notes cleanly
        XCTAssertThrowsError(try repo.unlockNote(id: noteA.id, password: "InitialPass#1"))
        XCTAssertThrowsError(try repo.unlockNote(id: noteB.id, password: "InitialPass#1"))
        let unlockedA = try repo.unlockNote(id: noteA.id, password: "RotatedPass#2")
        let unlockedB = try repo.unlockNote(id: noteB.id, password: "RotatedPass#2")
        XCTAssertTrue(unlockedA.plainText.contains(secretA))
        XCTAssertTrue(unlockedB.plainText.contains(secretB))

        // Still zero FTS rows on disk for both locked notes
        let ftsCount = try db.perform { conn in
            try conn.scalarInt("SELECT COUNT(*) FROM notes_fts;")
        }
        XCTAssertEqual(ftsCount, 0)
    }

    // MARK: - 6. MathNotes Chained Variables, Units & Error Resilience

    func testMathNotesComprehensiveAndErrorResilience() {
        let engine = MathNotesEngine()

        // Chained variables across lines
        let lines = [
            "base = 1000",
            "bonus = base * 0.25",
            "gross = base + bonus =",
            "tax = 20% of gross =",
            "net = gross - tax =",
            "with_tip = net + 10% =",
            "with_discount = net - 10% =",
            "distance = (5 + 5) km to mi ="
        ]
        let evals = engine.evaluateLines(lines)
        XCTAssertEqual(evals[2].evaluation?.formattedResult, "1250")
        XCTAssertEqual(evals[3].evaluation?.formattedResult, "250")
        XCTAssertEqual(evals[4].evaluation?.formattedResult, "1000")
        XCTAssertEqual(evals[5].evaluation?.formattedResult, "1100")
        XCTAssertEqual(evals[6].evaluation?.formattedResult, "900")
        XCTAssertEqual(evals[7].evaluation?.formattedResult, "6.21 mi")

        // Functions & constants
        XCTAssertEqual(engine.evaluate("sin(0) + cos(0) + exp(0) =")?.formattedResult, "2")
        XCTAssertEqual(engine.evaluate("log(1000) + ln(e) =")?.formattedResult, "4")
        XCTAssertEqual(engine.evaluate("floor(3.9) + ceil(3.1) =")?.formattedResult, "7")
        XCTAssertEqual(engine.evaluate("2 ^ 3 ^ 2 =")?.formattedResult, "512")
        XCTAssertEqual(engine.evaluate("min(1,200) =")?.formattedResult, "1")

        // Temperature & data & time conversions
        XCTAssertEqual(engine.evaluate("-40 f to c =")?.formattedResult, "-40 °C")
        XCTAssertEqual(engine.evaluate("0 c to k =")?.formattedResult, "273.15 K")
        XCTAssertEqual(engine.evaluate("1 tb to gb =")?.formattedResult, "1024 GB")
        XCTAssertEqual(engine.evaluate("120 sec to min =")?.formattedResult, "2 min")

        // Error & malformed resilience (must return nil, never crash or return NaN/Inf)
        let invalidInputs = [
            "10 / 0 =",
            "10 % 0 =",
            "sqrt(-4) =",
            "log(0) =",
            "log(-10) =",
            "ln(0) =",
            "2 ^ 10000 =",
            "((1 + 2 =",
            "1 + * 2 =",
            "unknown_var + 5 =",
            "10 km to kg =", // incompatible unit categories
            "just some text =",
            "==="
        ]
        for bad in invalidInputs {
            XCTAssertNil(engine.evaluate(bad), "Expected nil for invalid math input: \(bad)")
        }
    }

    // MARK: - 7. BackupManager Full Round-Trip (Unlocked + Locked + Attachments + Nested Folders)

    func testBackupManagerFullRoundTripWithLockedNotesAndAttachments() throws {
        let parent = try repo.createFolder(name: "RootWork")
        let child = try repo.createFolder(name: "SubSpecs", parentId: parent.id)

        let target = try repo.createNote(inFolder: parent.id, document: .fromPlainText("Spec Target\nCore details #spec"))
        let linked = try repo.createNote(inFolder: child.id, document: .fromPlainText("Linked Note\nPoints to [[Spec Target]] #link"))
        _ = try repo.createVersionSnapshot(for: target.id, reason: "BackupV1")

        let secretNote = try repo.createNote(inFolder: child.id, document: .fromPlainText("Secret Backup\nHiddenBackupPhrase42"))
        _ = try repo.lockNote(id: secretNote.id, password: "BackupLockPass")

        let binaryData = Data((0..<256).map { UInt8($0) })
        let att = try store.saveData(binaryData, noteId: linked.id, filename: "diagram.bin")
        try repo.saveAttachment(att)

        let sf = SmartFolder(name: "Specs", rules: [.tag("spec")])
        try repo.saveSmartFolder(sf)

        var customSettings = AppSettings()
        customSettings.appearance = .light
        customSettings.defaultFontSize = 17
        try repo.saveSettings(customSettings)

        let backupOut = tempDir.appendingPathComponent("FullBackup.aexusbackup", isDirectory: true)
        try BackupManager().exportBackup(from: repo, to: backupOut)

        // Restore into brand-new isolated DB & AttachmentStore
        let restoreRoot = tempDir.appendingPathComponent("RestoredEnv", isDirectory: true)
        try FileManager.default.createDirectory(at: restoreRoot, withIntermediateDirectories: true)
        let restoreDB = try DatabaseManager(databaseURL: restoreRoot.appendingPathComponent("restored.sqlite"))
        let restoreStore = AttachmentStore(baseURL: restoreRoot)
        let restoreRepo = NoteRepository(database: restoreDB, attachmentStore: restoreStore)

        try BackupManager().restoreBackup(from: backupOut, into: restoreRepo)

        // Verify nested folder hierarchy
        XCTAssertEqual(try restoreRepo.fetchFolder(id: child.id)?.parentId, parent.id)
        // Verify links & versions restored
        XCTAssertEqual(try restoreRepo.fetchBacklinks(for: target.id).map(\.sourceNoteId), [linked.id])
        XCTAssertEqual(try restoreRepo.fetchVersions(for: target.id).count, 1)
        // Verify attachment bytes intact
        let restoredAtts = try restoreRepo.fetchAttachments(for: linked.id)
        XCTAssertEqual(restoredAtts.count, 1)
        XCTAssertEqual(try restoreStore.readData(for: restoredAtts[0]), binaryData)
        // Verify locked note remains locked, zero FTS leak, and decrypts cleanly
        let restoredLocked = try XCTUnwrap(try restoreRepo.fetchNote(id: secretNote.id))
        XCTAssertTrue(restoredLocked.isLocked)
        XCTAssertTrue(try SearchEngine(repository: restoreRepo, database: restoreDB).search(query: "HiddenBackupPhrase42").isEmpty)
        let decrypted = try restoreRepo.unlockNote(id: secretNote.id, password: "BackupLockPass")
        XCTAssertTrue(decrypted.plainText.contains("HiddenBackupPhrase42"))
        // Verify settings & smart folders
        XCTAssertEqual(try restoreRepo.loadSettings(), customSettings)
        XCTAssertEqual(try restoreRepo.fetchAllSmartFolders().map(\.name), ["Specs"])
    }

    // MARK: - 8. ImportExportService Round-Trip & Escaping

    func testImportExportServiceEscapingAndAllFormats() throws {
        let service = ImportExportService()
        let folder = try repo.defaultNotesFolder()
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Security <script> & \"Quotes\"")]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Checklist & Code")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Verify & sanitize <tags>")], isChecked: false),
                RichParagraph(style: .blockQuote, runs: [TextRun(text: "Quoted line")]),
                RichParagraph(style: .numberedList, runs: [TextRun(text: "Step one")]),
                RichParagraph(style: .numberedList, runs: [TextRun(text: "Step two")]),
                RichParagraph(style: .monostyled, runs: [TextRun(text: "if a < b && c > d { print(\"ok\") }")], codeLanguage: "swift")
            ]),
            .divider(id: UUID())
        ])
        let note = try repo.createNote(inFolder: folder.id, document: doc)

        // HTML must escape dangerous characters cleanly
        let html = service.exportHTML(note)
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertTrue(html.contains("&amp;"))
        XCTAssertTrue(html.contains("&quot;Quotes&quot;"))

        // Markdown export + re-import round-trip
        let md = service.exportMarkdown(note)
        XCTAssertTrue(md.contains("1. Step one"))
        XCTAssertTrue(md.contains("2. Step two"))
        XCTAssertTrue(md.contains("```swift"))
        XCTAssertTrue(md.contains("---"))
        let mdURL = tempDir.appendingPathComponent("roundtrip.md")
        try md.write(to: mdURL, atomically: true, encoding: .utf8)
        let importedMD = try service.importFile(at: mdURL)
        XCTAssertEqual(importedMD.title, "Security <script> & \"Quotes\"")

        // RTF export + re-import
        let rtfData = try service.exportRTF(note)
        let rtfURL = tempDir.appendingPathComponent("roundtrip.rtf")
        try rtfData.write(to: rtfURL)
        let importedRTF = try service.importFile(at: rtfURL)
        XCTAssertTrue(importedRTF.title.contains("Security"))

        // TXT export + re-import
        let txt = service.exportPlainText(note)
        let txtURL = tempDir.appendingPathComponent("roundtrip.txt")
        try txt.write(to: txtURL, atomically: true, encoding: .utf8)
        let importedTXT = try service.importFile(at: txtURL)
        XCTAssertEqual(importedTXT.title, "Security <script> & \"Quotes\"")

        // HTML file import
        let htmlURL = tempDir.appendingPathComponent("roundtrip.html")
        try html.write(to: htmlURL, atomically: true, encoding: .utf8)
        let importedHTML = try service.importFile(at: htmlURL)
        XCTAssertTrue(importedHTML.title.contains("Security"))

        // PDF header & non-empty vector output
        let pdfData = try service.exportPDF(note)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF-".utf8)))
        XCTAssertGreaterThan(pdfData.count, 500)

        // Unsupported format error
        let badURL = tempDir.appendingPathComponent("archive.zip")
        try Data().write(to: badURL)
        XCTAssertThrowsError(try service.importFile(at: badURL))
    }

    // MARK: - 9. Wave-3 Audit Regression Tests (Security, Privacy, Atomicity, Containment)

    func testLockNoteWipesVersionsAndOCRAndBlocksVersionRestore() throws {
        let note = try repo.createNote(
            document: NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "Sensitive Receipt")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Secret step")], isChecked: false)
                ])
            ])
        )
        let version = try repo.createVersionSnapshot(for: note.id, reason: "Pre-Lock Snapshot")
        let att = try store.saveData(Data("img".utf8), noteId: note.id, filename: "scan.png")
        try repo.saveAttachment(att)
        try repo.updateAttachmentOCR(id: att.id, ocrText: "SecretAccountNumber994411")

        XCTAssertEqual(try repo.fetchVersions(for: note.id).count, 1)
        XCTAssertEqual(try repo.fetchAttachments(for: note.id).first?.ocrText, "SecretAccountNumber994411")

        let locked = try repo.lockNote(id: note.id, password: "StrongLock!1")
        XCTAssertTrue(locked.isLocked)
        XCTAssertFalse(locked.hasChecklist)
        XCTAssertFalse(locked.hasAttachments)
        XCTAssertEqual(locked.wordCount, 0)

        // Versions purged and attachment OCR scrubbed on disk.
        XCTAssertTrue(try repo.fetchVersions(for: note.id).isEmpty)
        XCTAssertNil(try repo.fetchAttachments(for: note.id).first?.ocrText)

        // Restoring a previously captured version onto a locked note MUST fail.
        XCTAssertThrowsError(try repo.restoreVersion(version))

        // Locked note must NOT match non-`.locked` SearchEngine filters or SmartFolder rules.
        let searchEngine = SearchEngine(repository: repo, database: db)
        XCTAssertTrue(try searchEngine.search(query: "", filters: [.checklists]).isEmpty)
        XCTAssertTrue(try searchEngine.search(query: "", filters: [.attachments]).isEmpty)
        XCTAssertTrue(try searchEngine.search(query: "", filters: [.locked, .checklists]).isEmpty)
        XCTAssertEqual(try searchEngine.search(query: "", filters: [.locked]).map(\.id), [note.id])
        XCTAssertTrue(try searchEngine.search(query: "SecretAccountNumber994411").isEmpty)
    }

    func testDarkModeRTFAndPDFExportUsesExplicitDarkInk() throws {
        let note = try repo.createNote(document: .fromPlainText("Dark Mode Export\nAlways readable black ink"))
        let service = ImportExportService()

        #if canImport(AppKit)
        var rtfData = Data()
        var pdfData = Data()
        var exportError: Error?
        if let dark = NSAppearance(named: .darkAqua) {
            dark.performAsCurrentDrawingAppearance {
                do {
                    rtfData = try service.exportRTF(note)
                    pdfData = try service.exportPDF(note)
                } catch {
                    exportError = error
                }
            }
        } else {
            rtfData = try service.exportRTF(note)
            pdfData = try service.exportPDF(note)
        }
        if let exportError { throw exportError }

        let decodedRTF = try NSAttributedString(
            data: rtfData,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        )
        XCTAssertTrue(decodedRTF.string.contains("Dark Mode Export"))
        if let fg = decodedRTF.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
           let srgb = fg.usingColorSpace(.sRGB) {
            XCTAssertLessThan(srgb.redComponent, 0.2)
            XCTAssertLessThan(srgb.greenComponent, 0.2)
            XCTAssertLessThan(srgb.blueComponent, 0.2)
        }
        #else
        let pdfData = try service.exportPDF(note)
        #endif

        XCTAssertTrue(pdfData.starts(with: Data("%PDF-".utf8)))
        XCTAssertTrue(OCRService().extractText(fromPDFData: pdfData)?.contains("Dark Mode Export") == true)
    }

    func testAttachmentStoreBlocksPathTraversalAndBackupRestoresMasterPasswordAtomically() throws {
        // Path traversal rejection
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "../../etc/passwd"))
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "/etc/passwd"))
        XCTAssertThrowsError(try store.validatedFileURL(relativePath: "Attachments/../../../secret.txt"))
        let clampedURL = store.fileURL(relativePath: "../../etc/passwd")
        XCTAssertTrue(clampedURL.standardizedFileURL.path.hasPrefix(store.baseURL.standardizedFileURL.resolvingSymlinksInPath().path))

        // Backup preserves master password metadata and restores cleanly onto a brand-new DB.
        try crypto.setMasterPassword("VaultMaster#42", hint: "Answer")
        let note = try repo.createNote(document: .fromPlainText("Locked Vault\nTopSecretBackupBody"))
        _ = try repo.lockNote(id: note.id, password: "VaultMaster#42")

        let backupURL = tempDir.appendingPathComponent("MasterBackup.aexusbackup", isDirectory: true)
        try BackupManager().exportBackup(from: repo, to: backupURL)

        let cleanDir = tempDir.appendingPathComponent("CleanRestore", isDirectory: true)
        try FileManager.default.createDirectory(at: cleanDir, withIntermediateDirectories: true)
        let cleanDB = try DatabaseManager(databaseURL: cleanDir.appendingPathComponent("clean.sqlite"))
        let cleanStore = AttachmentStore(baseURL: cleanDir)
        let cleanRepo = NoteRepository(database: cleanDB, attachmentStore: cleanStore)

        // Pre-populate an attachment in cleanStore and test that a corrupt backup does NOT wipe cleanStore.
        let existingNote = try cleanRepo.createNote(document: .fromPlainText("Existing\nKeep me"))
        let existingAtt = try cleanStore.saveData(Data("keep".utf8), noteId: existingNote.id, filename: "keep.txt")
        try cleanRepo.saveAttachment(existingAtt)

        let badBackupDir = tempDir.appendingPathComponent("BadBackup.aexusbackup", isDirectory: true)
        try FileManager.default.createDirectory(at: badBackupDir, withIntermediateDirectories: true)
        try Data("not-valid-json".utf8).write(to: badBackupDir.appendingPathComponent("manifest.json"))
        XCTAssertThrowsError(try BackupManager().restoreBackup(from: badBackupDir, into: cleanRepo))
        XCTAssertEqual(try cleanStore.readData(for: existingAtt), Data("keep".utf8))

        // Now restore the valid backup and verify master password + locked note work immediately!
        try BackupManager().restoreBackup(from: backupURL, into: cleanRepo)
        XCTAssertTrue(cleanRepo.cryptoService.hasMasterPassword())
        XCTAssertEqual(cleanRepo.cryptoService.passwordHint(), "Answer")
        XCTAssertTrue(cleanRepo.cryptoService.verifyMasterPassword("VaultMaster#42"))
        XCTAssertFalse(cleanRepo.cryptoService.verifyMasterPassword("WrongPass"))
        let unlocked = try cleanRepo.unlockNote(id: note.id, password: "VaultMaster#42")
        XCTAssertTrue(unlocked.plainText.contains("TopSecretBackupBody"))
    }

    func testAtomicPasswordChangeDeletedLinksExclusionAttachmentDeleteFTSAndCorruptJSONGuard() throws {
        // 1. Atomic master password change rejects empty new password without mutating locked notes.
        try crypto.setMasterPassword("PassOne#1", hint: "One")
        let secret = try repo.createNote(document: .fromPlainText("Atomic Vault\nAtomicPayload"))
        _ = try repo.lockNote(id: secret.id, password: "PassOne#1")
        XCTAssertThrowsError(try repo.changeMasterPasswordAndReencryptLockedNotes(old: "PassOne#1", new: ""))
        XCTAssertTrue(crypto.verifyMasterPassword("PassOne#1"))
        XCTAssertTrue(try repo.unlockNote(id: secret.id, password: "PassOne#1").plainText.contains("AtomicPayload"))

        // 2. Soft-deleted notes excluded from outgoing/backlinks/allLinks, and restored cleanly.
        let target = try repo.createNote(document: .fromPlainText("Target Hub\nCenter"))
        let source = try repo.createNote(document: .fromPlainText("Source Spoke\nLinks to [[Target Hub]]"))
        XCTAssertEqual(try repo.fetchBacklinks(for: target.id).map(\.sourceNoteId), [source.id])
        XCTAssertEqual(try repo.fetchOutgoingLinks(for: source.id).map(\.targetNoteId), [target.id])

        try repo.softDeleteNote(id: source.id)
        XCTAssertTrue(try repo.fetchBacklinks(for: target.id).isEmpty)
        XCTAssertTrue(try repo.fetchAllLinks().isEmpty)

        try repo.restoreNote(id: source.id)
        XCTAssertEqual(try repo.fetchBacklinks(for: target.id).map(\.sourceNoteId), [source.id])

        // 3. Deleting attachment recomputes has_attachments and purges OCR text from FTS5.
        let docNote = try repo.createNote(document: .fromPlainText("OCR Note\nPlain body"))
        let att = try store.saveData(Data("pdf".utf8), noteId: docNote.id, filename: "invoice.pdf")
        try repo.saveAttachment(att)
        try repo.updateAttachmentOCR(id: att.id, ocrText: "UniqueInvoiceToken5511")
        let search = SearchEngine(repository: repo, database: db)
        XCTAssertEqual(try search.search(query: "UniqueInvoiceToken5511").map(\.id), [docNote.id])
        XCTAssertEqual(try repo.fetchNote(id: docNote.id)?.hasAttachments, true)

        try repo.deleteAttachment(id: att.id)
        XCTAssertEqual(try repo.fetchNote(id: docNote.id)?.hasAttachments, false)
        XCTAssertTrue(try search.search(query: "UniqueInvoiceToken5511").isEmpty)

        // 4. Corrupt document_json is NOT silently overwritten by empty saveNote or restoreNote.
        let corruptNote = try repo.createNote(document: .fromPlainText("Corrupt Candidate\nOriginal text"))
        let rawCorruptBytes = Data("{corrupt-json".utf8)
        try db.perform { conn in
            try conn.run("UPDATE notes SET document_json = ? WHERE id = ?;", params: [.blob(rawCorruptBytes), .uuid(corruptNote.id)])
        }
        let fetchedCorrupt = try XCTUnwrap(try repo.fetchNote(id: corruptNote.id))
        XCTAssertThrowsError(try repo.saveNote(fetchedCorrupt)) { error in
            guard case RepositoryError.corruptedDocument = error else {
                XCTFail("Expected corruptedDocument error, got \(error)")
                return
            }
        }
        // Raw corrupted bytes remain intact on disk.
        let persistedBlob = try db.perform { conn in
            try conn.queryOne("SELECT document_json FROM notes WHERE id = ?;", params: [.uuid(corruptNote.id)]) { $0.blob(0) } ?? nil
        }
        XCTAssertEqual(persistedBlob, rawCorruptBytes)

        // 5. Schema PRAGMA user_version tracking is populated.
        XCTAssertEqual(try db.currentSchemaVersion(), DatabaseManager.currentSchemaVersion)
        XCTAssertGreaterThanOrEqual(try db.currentSchemaVersion(), 1)
    }

    func testSaveAttachmentAndUpdateOCROnLockedNoteNeverLeaksOCRorMetadata() throws {
        let note = try repo.createNote(document: .fromPlainText("Locked OCR Vault\nSecret body"))
        _ = try repo.lockNote(id: note.id, password: "VaultPass#99")

        var att = try store.saveData(Data("scan".utf8), noteId: note.id, filename: "locked_scan.png")
        att.ocrText = "LeakedSaveOCR9988"
        try repo.saveAttachment(att)
        try repo.updateAttachmentOCR(id: att.id, ocrText: "LeakedAsyncOCR7766")

        let fetchedAtt = try XCTUnwrap(try repo.fetchAttachments(for: note.id).first)
        XCTAssertNil(fetchedAtt.ocrText)

        let fetchedNote = try XCTUnwrap(try repo.fetchNote(id: note.id))
        XCTAssertFalse(fetchedNote.hasAttachments)

        let rawCheck = try db.perform { conn -> (hasAttachments: Int, ocrIsNull: Bool, ftsCount: Int) in
            let hasAtt = try conn.scalarInt("SELECT has_attachments FROM notes WHERE id = ?;", params: [.uuid(note.id)])
            let ocrNull = try conn.queryOne(
                "SELECT ocr_text IS NULL FROM attachments WHERE id = ?;",
                params: [.uuid(att.id)]
            ) { $0.bool(0) } ?? false
            let fts = try conn.scalarInt("SELECT COUNT(*) FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
            return (hasAtt, ocrNull, fts)
        }
        XCTAssertEqual(rawCheck.hasAttachments, 0)
        XCTAssertTrue(rawCheck.ocrIsNull)
        XCTAssertEqual(rawCheck.ftsCount, 0)
    }

    // MARK: - 10. 500-Note + 40-Folder Performance Benchmark Regression Test

    func testPerformanceBenchmark500Notes40FoldersAndCoreEngines() throws {
        // Seed 40 folders (10 top-level + 30 nested subfolders)
        var folders: [Folder] = []
        folders.reserveCapacity(40)
        for rootIdx in 0..<10 {
            let root = try repo.createFolder(name: "PerfRoot-\(rootIdx)")
            folders.append(root)
            for subIdx in 0..<3 {
                let sub = try repo.createFolder(name: "PerfSub-\(rootIdx)-\(subIdx)", parentId: root.id)
                folders.append(sub)
            }
        }
        XCTAssertEqual(folders.count, 40)

        // Build & seed 500 structured notes across all 40 folders
        var documents: [NoteDocument] = []
        documents.reserveCapacity(500)
        for i in 1...500 {
            let folder = folders[(i - 1) % folders.count]
            let tag = (i % 4 == 0) ? "#perf/core" : ((i % 2 == 0) ? "#perf/ui" : "#general")
            let needle = (i % 25 == 0) ? "UltraFastNeedleToken" : "RoutineWorkspaceNote"
            var paragraphs: [RichParagraph] = [
                RichParagraph(style: .title, runs: [TextRun(text: "Performance Note \(i)")]),
                RichParagraph(style: .body, runs: [TextRun(text: "\(needle) entry \(i) \(tag)")])
            ]
            if i % 5 == 0 {
                paragraphs.append(
                    RichParagraph(style: .checklist, runs: [TextRun(text: "Verify task \(i)")], isChecked: i > 400)
                )
            }
            if i % 20 == 0 {
                paragraphs.append(
                    RichParagraph(style: .body, runs: [TextRun(text: "See [[Performance Note 1]] for reference")])
                )
            }
            let doc = NoteDocument(segments: [.richText(id: UUID(), paragraphs: paragraphs)])
            documents.append(doc)
            _ = try repo.createNote(inFolder: folder.id, document: doc, isPinned: i <= 8)
        }

        let allNotes = try repo.fetchAllNotes()
        XCTAssertEqual(allNotes.count, 500)

        let engine = SearchEngine(repository: repo, database: db)
        let smartFolder = SmartFolder(
            name: "Core Open Checklists",
            matchMode: .all,
            rules: [.tag("perf/core"), .checklist(.hasUnchecked)]
        )

        // Benchmark core analysis + smart folder evaluation + FTS5 search across 500 notes
        let benchStart = CFAbsoluteTimeGetCurrent()

        var analyzedCount = 0
        for doc in documents {
            let metrics = LinkAndTagParser.analyze(document: doc)
            if !metrics.title.isEmpty {
                analyzedCount += 1
            }
        }
        let smartMatches = SmartFolderEvaluator.evaluate(smartFolder, notes: allNotes, attachments: [])
        let searchMatches = try engine.search(query: "UltraFastNeedleToken", limit: 100)

        let elapsed = CFAbsoluteTimeGetCurrent() - benchStart

        XCTAssertEqual(analyzedCount, 500)
        XCTAssertEqual(smartMatches.count, 20) // multiples of 20 in 1...400 (unchecked #perf/core)
        XCTAssertEqual(searchMatches.count, 20) // multiples of 25 in 1...500
        XCTAssertLessThan(elapsed, 0.5, "500-note LinkAndTagParser + SmartFolderEvaluator + SearchEngine should complete in <0.5s (took \(String(format: "%.3f", elapsed))s)")
    }
}
