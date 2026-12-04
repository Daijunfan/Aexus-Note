import AppKit
import Foundation
import UniformTypeIdentifiers

/// Errors thrown by `AttachmentStore` when validating or managing files on disk.
public enum AttachmentStoreError: Error, LocalizedError, Sendable {
    case invalidRelativePath(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRelativePath(let path):
            return "Invalid or unsafe attachment path: \(path)"
        }
    }
}

/// Manages binary attachment files on disk under `attachmentsRootURL/<noteId>/` (defaulting to `baseURL/Attachments/<noteId>/`).
public final class AttachmentStore: Sendable {
    public let baseURL: URL
    public let attachmentsRootURL: URL
    private let standardizedBaseURL: URL
    private let standardizedAttachmentsRootURL: URL
    private let hasCustomAttachmentsRoot: Bool

    public static func defaultBaseURL() -> URL {
        if let rawDB = ProcessInfo.processInfo.environment["AEXUS_DB_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawDB.isEmpty {
            let dbURL = DatabaseManager.resolveEnvironmentPath(rawDB, isDirectory: false)
            return dbURL.deletingLastPathComponent()
        }
        return DatabaseManager.defaultAppSupportURL()
    }

    public static func defaultAttachmentsRootURL() -> URL? {
        guard let raw = ProcessInfo.processInfo.environment["AEXUS_ATTACHMENTS_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return DatabaseManager.resolveEnvironmentPath(raw, isDirectory: true)
    }

    public init(
        baseURL: URL = AttachmentStore.defaultBaseURL(),
        attachmentsRootURL: URL? = AttachmentStore.defaultAttachmentsRootURL()
    ) {
        self.baseURL = baseURL
        self.standardizedBaseURL = baseURL.standardizedFileURL
        if let explicitRoot = attachmentsRootURL {
            self.attachmentsRootURL = explicitRoot
            self.standardizedAttachmentsRootURL = explicitRoot.standardizedFileURL
            self.hasCustomAttachmentsRoot = true
        } else {
            let defaultRoot = baseURL.appendingPathComponent("Attachments", isDirectory: true)
            self.attachmentsRootURL = defaultRoot
            self.standardizedAttachmentsRootURL = defaultRoot.standardizedFileURL
            self.hasCustomAttachmentsRoot = false
        }
    }

    public func directoryURL(for noteId: UUID) -> URL {
        attachmentsRootURL.appendingPathComponent(noteId.uuidString, isDirectory: true)
    }

    /// Validates that `relativePath` cannot traverse or escape the sandboxed attachments root via `..`, absolute paths, or symlinks.
    public func validatedFileURL(relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("\\"),
              !trimmed.hasPrefix("~") else {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        let normalizedSeparators = trimmed.contains("\\")
            ? trimmed.replacingOccurrences(of: "\\", with: "/")
            : trimmed
        let rawComponents = normalizedSeparators.split(separator: "/", omittingEmptySubsequences: false)
        if rawComponents.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        let canonicalRoot: URL
        let effectiveRelative: String
        if hasCustomAttachmentsRoot {
            canonicalRoot = standardizedAttachmentsRootURL.resolvingSymlinksInPath()
            if normalizedSeparators == "Attachments" {
                throw AttachmentStoreError.invalidRelativePath(relativePath)
            } else if normalizedSeparators.hasPrefix("Attachments/") {
                effectiveRelative = String(normalizedSeparators.dropFirst("Attachments/".count))
            } else {
                effectiveRelative = normalizedSeparators
            }
        } else {
            canonicalRoot = standardizedBaseURL.resolvingSymlinksInPath()
            effectiveRelative = normalizedSeparators
        }

        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        let candidate = canonicalRoot.appendingPathComponent(effectiveRelative).standardizedFileURL
        guard candidate.path.hasPrefix(rootPrefix) else {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        // If the path already exists on disk, verify symlink resolution also stays inside the allowed root.
        if FileManager.default.fileExists(atPath: candidate.path) {
            let resolved = candidate.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(rootPrefix) else {
                throw AttachmentStoreError.invalidRelativePath(relativePath)
            }
        }
        return candidate
    }

    public func fileURL(relativePath: String) -> URL {
        if let safe = try? validatedFileURL(relativePath: relativePath) {
            return safe
        }
        // Fail closed inside the sandboxed attachments root rather than escaping baseURL.
        return attachmentsRootURL.appendingPathComponent("_blocked_\(UUID().uuidString)")
    }

    public func fileURL(for attachment: Attachment) -> URL {
        fileURL(relativePath: attachment.relativePath)
    }

    /// Returns a hardware-downsampled, LRU-cached thumbnail image for `attachment` (image, sketch, or PDF).
    public func cachedOrDecodedThumbnail(
        for attachment: Attachment,
        maxPixelSize: CGFloat = 360,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        AexusRenderCache.shared.thumbnail(
            for: attachment,
            store: self,
            maxPixelSize: maxPixelSize,
            scale: scale
        )
    }

    /// Writes raw attachment bytes to disk and returns a populated `Attachment` model.
    public func saveData(
        _ data: Data,
        noteId: UUID,
        filename: String,
        attachmentId: UUID = UUID(),
        kind: AttachmentKind? = nil,
        mimeType: String? = nil,
        utTypeIdentifier: String? = nil
    ) throws -> Attachment {
        let sanitizedName = Self.sanitizeFilename(filename)
        let (relativePath, destinationURL) = try newAttachmentLocation(directory: noteId.uuidString, attachmentId: attachmentId, filename: sanitizedName)
        let invalidationURLs = cacheInvalidationURLs(relativePath: relativePath, resolvedURL: destinationURL)
        try data.write(to: destinationURL, options: .atomic)
        for url in invalidationURLs { AexusRenderCache.shared.invalidate(url: url) }

        let inferred = Self.inferMetadata(forFilename: sanitizedName, explicitKind: kind)
        return Attachment(
            id: attachmentId,
            noteId: noteId,
            kind: kind ?? inferred.kind,
            filename: sanitizedName,
            mimeType: mimeType ?? inferred.mimeType,
            utTypeIdentifier: utTypeIdentifier ?? inferred.utTypeIdentifier,
            byteSize: Int64(data.count),
            relativePath: relativePath
        )
    }

    func copyAttachment(_ attachment: Attachment, toNote noteId: UUID) throws -> Attachment {
        try copyAttachment(attachment, ownerId: noteId, directory: noteId.uuidString)
    }

    func copyAttachment(_ attachment: Attachment, toTemplate templateId: UUID) throws -> Attachment {
        try copyAttachment(attachment, ownerId: templateId, directory: "Templates/\(templateId.uuidString)")
    }

    private func copyAttachment(_ attachment: Attachment, ownerId: UUID, directory: String) throws -> Attachment {
        var copy = attachment
        copy.id = UUID()
        copy.noteId = ownerId
        let sourceURL = try validatedFileURL(relativePath: attachment.relativePath).resolvingSymlinksInPath()
        let (relativePath, destinationURL) = try newAttachmentLocation(
            directory: directory,
            attachmentId: copy.id,
            filename: Self.sanitizeFilename(copy.filename)
        )
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        copy.relativePath = relativePath
        return copy
    }

    private func newAttachmentLocation(directory: String, attachmentId: UUID, filename: String) throws -> (String, URL) {
        let relativePath = "Attachments/\(directory)/\(attachmentId.uuidString)-\(filename)"
        let url = try validatedFileURL(relativePath: relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (relativePath, url)
    }

    /// Prepares both existing cache identities without changing the filesystem operation URL.
    private func cacheInvalidationURLs(relativePath: String, resolvedURL: URL? = nil) -> [URL] {
        let normalized = relativePath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        let root = hasCustomAttachmentsRoot ? standardizedAttachmentsRootURL : standardizedBaseURL
        let effectiveRelative: String
        if hasCustomAttachmentsRoot, normalized.hasPrefix("Attachments/") {
            effectiveRelative = String(normalized.dropFirst("Attachments/".count))
        } else {
            effectiveRelative = normalized
        }
        let lexical = root.appendingPathComponent(effectiveRelative).standardizedFileURL
        // Match validatedFileURL: resolve the root, not descendant file/directory symlinks.
        let resolved = (resolvedURL ?? root.resolvingSymlinksInPath()
            .appendingPathComponent(effectiveRelative)).standardizedFileURL
        return lexical.path == resolved.path ? [resolved] : [resolved, lexical]
    }

    /// Copies an existing file URL into the managed attachment store.
    public func importFile(
        from sourceURL: URL,
        noteId: UUID,
        attachmentId: UUID = UUID(),
        kind: AttachmentKind? = nil
    ) throws -> Attachment {
        let data = try Data(contentsOf: sourceURL)
        return try saveData(
            data,
            noteId: noteId,
            filename: sourceURL.lastPathComponent,
            attachmentId: attachmentId,
            kind: kind
        )
    }

    /// Reads attachment bytes from disk.
    public func readData(for attachment: Attachment) throws -> Data {
        let url = try validatedFileURL(relativePath: attachment.relativePath)
        return try Data(contentsOf: url)
    }

    /// Deletes a single attachment file from disk if present and evicts cached thumbnails.
    public func deleteAttachmentFile(_ attachment: Attachment) throws {
        let url = try validatedFileURL(relativePath: attachment.relativePath)
        let invalidationURLs = cacheInvalidationURLs(relativePath: attachment.relativePath, resolvedURL: url)
        defer {
            for invalidationURL in invalidationURLs { AexusRenderCache.shared.invalidate(url: invalidationURL) }
        }
        for invalidationURL in invalidationURLs { AexusRenderCache.shared.invalidate(url: invalidationURL) }
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Deletes the entire attachment directory for a permanently deleted note and evicts cached thumbnails.
    public func deleteNoteDirectory(noteId: UUID) throws {
        let dir = directoryURL(for: noteId)
        let invalidationURLs = cacheInvalidationURLs(relativePath: "Attachments/\(noteId.uuidString)")
        defer {
            for url in invalidationURLs { AexusRenderCache.shared.invalidatePrefix(directoryURL: url) }
        }
        for url in invalidationURLs { AexusRenderCache.shared.invalidatePrefix(directoryURL: url) }
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    /// Computes total disk bytes used across all managed attachments.
    public func totalStorageBytes() throws -> Int64 {
        guard FileManager.default.fileExists(atPath: attachmentsRootURL.path) else {
            return 0
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        let keySet = Set(keys)
        guard let enumerator = FileManager.default.enumerator(
            at: attachmentsRootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: keySet)
            if values.isRegularFile == true, let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "attachment.bin" : cleaned
    }

    private static func inferMetadata(
        forFilename filename: String,
        explicitKind: AttachmentKind?
    ) -> (kind: AttachmentKind, mimeType: String, utTypeIdentifier: String?) {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        let utType = ext.isEmpty ? nil : UTType(filenameExtension: ext)
        let mime = utType?.preferredMIMEType ?? "application/octet-stream"
        let uti = utType?.identifier

        if let explicitKind {
            return (explicitKind, mime, uti)
        }
        if let utType {
            if utType.conforms(to: .pdf) {
                return (.pdf, mime, uti)
            }
            if utType.conforms(to: .image) {
                return (.image, mime, uti)
            }
            if utType.conforms(to: .audio) {
                return (.audio, mime, uti)
            }
        }
        switch ext {
        case "pdf":
            return (.pdf, "application/pdf", uti ?? "com.adobe.pdf")
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp":
            return (.image, mime, uti)
        case "m4a", "mp3", "wav", "aac", "aiff", "caf":
            return (.audio, mime, uti)
        default:
            return (.file, mime, uti)
        }
    }
}
