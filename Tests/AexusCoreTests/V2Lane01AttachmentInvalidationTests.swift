import XCTest
import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AexusCore

final class V2Lane01AttachmentInvalidationTests: XCTestCase {
    private struct Fixture {
        let directory: URL
        let store: AttachmentStore
        let attachment: Attachment
        let lexicalURL: URL
        let resolvedURL: URL
        let unrelatedURL: URL
    }

    func testOverwriteInvalidatesLexicalAndResolverRootThumbnails() throws {
        let fixture = try Self.makeFixture()
        defer { Self.removeFixture(fixture) }
        try Self.warmThumbnails(in: fixture)

        let replacement = try Self.pngData(red: 0.8)
        let rewritten = try fixture.store.saveData(
            replacement,
            noteId: fixture.attachment.noteId,
            filename: fixture.attachment.filename,
            attachmentId: fixture.attachment.id,
            kind: .image
        )

        XCTAssertEqual(rewritten.relativePath, fixture.attachment.relativePath)
        Self.assertMutationInvalidatedBothPaths(in: fixture)
        XCTAssertEqual(try fixture.store.readData(for: rewritten), replacement)
    }

    func testFileDeletionInvalidatesLexicalAndResolverRootThumbnails() throws {
        let fixture = try Self.makeFixture()
        defer { Self.removeFixture(fixture) }
        try Self.warmThumbnails(in: fixture)

        try fixture.store.deleteAttachmentFile(fixture.attachment)

        Self.assertMutationInvalidatedBothPaths(in: fixture)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.lexicalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.resolvedURL.path))
    }

    func testDirectoryDeletionInvalidatesLexicalAndResolverRootThumbnails() throws {
        let fixture = try Self.makeFixture()
        defer { Self.removeFixture(fixture) }
        try Self.warmThumbnails(in: fixture)

        try fixture.store.deleteNoteDirectory(noteId: fixture.attachment.noteId)

        Self.assertMutationInvalidatedBothPaths(in: fixture)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: fixture.store.directoryURL(for: fixture.attachment.noteId).path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.resolvedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.unrelatedURL.path))
    }

    private static func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane01AttachmentInvalidation-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        do {
            let realRoot = directory.appendingPathComponent("real-attachments", isDirectory: true)
            let aliasRoot = directory.appendingPathComponent("alias-attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: realRoot, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: aliasRoot, withDestinationURL: realRoot)
            let store = AttachmentStore(baseURL: directory, attachmentsRootURL: aliasRoot)
            let data = try pngData(red: 0.2)
            let attachment = try store.saveData(
                data, noteId: UUID(), filename: "thumbnail.png", attachmentId: UUID(), kind: .image
            )
            let resolvedURL = try store.validatedFileURL(relativePath: attachment.relativePath)
            let lexicalURL = store.directoryURL(for: attachment.noteId)
                .appendingPathComponent(resolvedURL.lastPathComponent)
            let unrelated = try store.saveData(
                data, noteId: UUID(), filename: "unrelated.png", attachmentId: UUID(), kind: .image
            )
            let unrelatedURL = try store.validatedFileURL(relativePath: unrelated.relativePath)
            XCTAssertNotEqual(lexicalURL.standardizedFileURL.path, resolvedURL.standardizedFileURL.path)

            return Fixture(
                directory: directory,
                store: store,
                attachment: attachment,
                lexicalURL: lexicalURL,
                resolvedURL: resolvedURL,
                unrelatedURL: unrelatedURL
            )
        } catch {
            AexusRenderCache.shared.invalidatePrefix(directoryURL: directory)
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private static func warmThumbnails(in fixture: Fixture) throws {
        let cache = AexusRenderCache.shared
        _ = try XCTUnwrap(cache.thumbnail(for: fixture.lexicalURL))
        _ = try XCTUnwrap(cache.thumbnail(for: fixture.resolvedURL))
        _ = try XCTUnwrap(cache.thumbnail(for: fixture.unrelatedURL))
        XCTAssertNotNil(cache.peekThumbnail(for: fixture.lexicalURL))
        XCTAssertNotNil(cache.peekThumbnail(for: fixture.resolvedURL))
    }

    private static func assertMutationInvalidatedBothPaths(
        in fixture: Fixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let cache = AexusRenderCache.shared
        // peekThumbnail is memory-only and deliberately ignores stamp freshness.
        XCTAssertNil(cache.peekThumbnail(for: fixture.lexicalURL), file: file, line: line)
        XCTAssertNil(cache.peekThumbnail(for: fixture.resolvedURL), file: file, line: line)
        XCTAssertNotNil(cache.peekThumbnail(for: fixture.unrelatedURL), file: file, line: line)
    }

    private static func removeFixture(_ fixture: Fixture) {
        // Both aliases are children of this unique, already-resolved fixture root.
        AexusRenderCache.shared.invalidatePrefix(directoryURL: fixture.directory)
        try? FileManager.default.removeItem(at: fixture.directory)
    }

    private static func pngData(red: CGFloat) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 160, height: 80, bitsPerComponent: 8, bytesPerRow: 160 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: red, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 80))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
