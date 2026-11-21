import XCTest
@testable import AexusCore

final class CryptoAndPrivacyTests: XCTestCase {
    private var tempDir: URL!
    private var db: DatabaseManager!
    private var store: AttachmentStore!
    private var crypto: NoteCryptoService!
    private var repo: NoteRepository!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AexusCryptoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        db = try DatabaseManager(databaseURL: tempDir.appendingPathComponent("crypto.sqlite"))
        store = AttachmentStore(baseURL: tempDir)
        crypto = NoteCryptoService(database: db, keychainService: "com.aexus.notes.test.\(UUID().uuidString)")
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

    func testMasterPasswordLifecycleAndWrongPasswordRejection() throws {
        XCTAssertFalse(crypto.hasMasterPassword())
        try crypto.setMasterPassword("CorrectHorse42!", hint: "Horse")
        XCTAssertTrue(crypto.hasMasterPassword())
        XCTAssertEqual(crypto.passwordHint(), "Horse")
        XCTAssertTrue(crypto.verifyMasterPassword("CorrectHorse42!"))
        XCTAssertFalse(crypto.verifyMasterPassword("WrongPass"))

        XCTAssertThrowsError(try crypto.changeMasterPassword(old: "WrongPass", new: "NewPass99!"))
        try crypto.changeMasterPassword(old: "CorrectHorse42!", new: "NewPass99!", hint: "NewHint")
        XCTAssertFalse(crypto.verifyMasterPassword("CorrectHorse42!"))
        XCTAssertTrue(crypto.verifyMasterPassword("NewPass99!"))
        XCTAssertEqual(crypto.passwordHint(), "NewHint")
    }

    func testAESGCMRoundTripAndWrongPasswordThrows() throws {
        let doc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Vault Secrets")]),
                RichParagraph(style: .body, runs: [TextRun(text: "SuperTopSecretToken98765")])
            ])
        ])

        let encrypted1 = try crypto.encrypt(document: doc, password: "MySecretPassword")
        let encrypted2 = try crypto.encrypt(document: doc, password: "MySecretPassword")
        // Fresh 16-byte random salt + random GCM nonce means ciphertexts differ.
        XCTAssertNotEqual(encrypted1, encrypted2)
        XCTAssertNil(String(data: encrypted1, encoding: .utf8)?.range(of: "SuperTopSecretToken98765"))

        let decrypted = try crypto.decrypt(payload: encrypted1, password: "MySecretPassword")
        XCTAssertEqual(decrypted, doc)

        XCTAssertThrowsError(try crypto.decrypt(payload: encrypted1, password: "WrongPassword")) { error in
            guard case CryptoError.decryptionFailed = error else {
                XCTFail("Expected decryptionFailed, got \(error)")
                return
            }
        }
    }

    func testLockedNoteWipesPlaintextAndFTS5RowOnDisk() throws {
        let secretPhrase = "ConfidentialMergerCodewordXYZ"
        let doc = NoteDocument.fromPlainText("Private Strategy\n\(secretPhrase) #secret")
        let note = try repo.createNote(document: doc)

        // Before locking, FTS5 finds the phrase.
        let searchEngine = SearchEngine(repository: repo, database: db)
        XCTAssertEqual(try searchEngine.search(query: secretPhrase).count, 1)

        // Lock the note.
        let locked = try repo.lockNote(id: note.id, password: "VaultPass123")
        XCTAssertTrue(locked.isLocked)
        XCTAssertEqual(locked.plainText, "")
        XCTAssertEqual(locked.snippet, "")
        XCTAssertTrue(locked.document.segments.isEmpty)

        // Verify raw SQLite row has NULL document_json, empty plain_text, and ZERO FTS5 rows.
        let rawInspection = try db.perform { conn -> (hasDocJSON: Bool, plainText: String, ftsCount: Int, hasEncryptedBlob: Bool) in
            let rowInfo = try conn.queryOne(
                "SELECT document_json IS NOT NULL, plain_text, encrypted_payload IS NOT NULL FROM notes WHERE id = ?;",
                params: [.uuid(note.id)]
            ) { row in
                (row.bool(0), row.string(1), row.bool(2))
            }!
            let ftsCount = try conn.scalarInt("SELECT COUNT(*) FROM notes_fts WHERE note_id = ?;", params: [.uuid(note.id)])
            return (rowInfo.0, rowInfo.1, ftsCount, rowInfo.2)
        }
        XCTAssertFalse(rawInspection.hasDocJSON)
        XCTAssertEqual(rawInspection.plainText, "")
        XCTAssertEqual(rawInspection.ftsCount, 0)
        XCTAssertTrue(rawInspection.hasEncryptedBlob)

        // Search must NOT match locked note text.
        XCTAssertEqual(try searchEngine.search(query: secretPhrase).count, 0)
        XCTAssertEqual(try searchEngine.search(query: "Private").count, 0)
        // But `.locked` filter chip with empty query still lists locked notes cleanly.
        XCTAssertEqual(try searchEngine.search(query: "", filters: [.locked]).map(\.id), [note.id])

        // Wrong password fails unlock; right password decrypts full content.
        XCTAssertThrowsError(try repo.unlockNote(id: note.id, password: "BadPassword"))
        var unlocked = try repo.unlockNote(id: note.id, password: "VaultPass123")
        XCTAssertTrue(unlocked.plainText.contains(secretPhrase))

        // Saving edits while locked re-encrypts without leaking plaintext to disk.
        unlocked.document = .fromPlainText("Private Strategy\nUpdatedSecretAlpha999")
        _ = try repo.saveLockedNote(unlocked, password: "VaultPass123")
        XCTAssertEqual(try searchEngine.search(query: "UpdatedSecretAlpha999").count, 0)

        let reopened = try repo.unlockNote(id: note.id, password: "VaultPass123")
        XCTAssertTrue(reopened.plainText.contains("UpdatedSecretAlpha999"))

        // Removing lock restores normal storage + FTS5 search.
        let unencrypted = try repo.removeLock(id: note.id, password: "VaultPass123")
        XCTAssertFalse(unencrypted.isLocked)
        XCTAssertEqual(try searchEngine.search(query: "UpdatedSecretAlpha999").count, 1)
    }
}
