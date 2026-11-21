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

/// Manages binary attachment files on disk under `baseURL/Attachments/<noteId>/`.
public final class AttachmentStore: Sendable {
    public let baseURL: URL

    public static func defaultBaseURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("AexusNotes", isDirectory: true)
    }

    public init(baseURL: URL = AttachmentStore.defaultBaseURL()) {
        self.baseURL = baseURL
    }

    public var attachmentsRootURL: URL {
        baseURL.appendingPathComponent("Attachments", isDirectory: true)
    }

    public func directoryURL(for noteId: UUID) -> URL {
        attachmentsRootURL.appendingPathComponent(noteId.uuidString, isDirectory: true)
    }

    /// Validates that `relativePath` cannot traverse or escape `baseURL` via `..`, absolute paths, or symlinks.
    public func validatedFileURL(relativePath: String) throws -> URL {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("\0"),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("\\"),
              !trimmed.hasPrefix("~") else {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        let normalizedSeparators = trimmed.replacingOccurrences(of: "\\", with: "/")
        let rawComponents = normalizedSeparators.split(separator: "/", omittingEmptySubsequences: false)
        if rawComponents.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        let canonicalBase = baseURL.standardizedFileURL.resolvingSymlinksInPath()
        let basePrefix = canonicalBase.path.hasSuffix("/") ? canonicalBase.path : canonicalBase.path + "/"
        let candidate = canonicalBase.appendingPathComponent(normalizedSeparators).standardizedFileURL
        guard candidate.path.hasPrefix(basePrefix) else {
            throw AttachmentStoreError.invalidRelativePath(relativePath)
        }

        // If the path already exists on disk, verify symlink resolution also stays inside baseURL.
        if FileManager.default.fileExists(atPath: candidate.path) {
            let resolved = candidate.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(basePrefix) else {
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
        let noteDir = directoryURL(for: noteId)
        try FileManager.default.createDirectory(at: noteDir, withIntermediateDirectories: true)

        let storedFilename = "\(attachmentId.uuidString)-\(sanitizedName)"
        let relativePath = "Attachments/\(noteId.uuidString)/\(storedFilename)"
        let destinationURL = try validatedFileURL(relativePath: relativePath)
        try data.write(to: destinationURL, options: .atomic)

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

    /// Deletes a single attachment file from disk if present.
    public func deleteAttachmentFile(_ attachment: Attachment) throws {
        let url = try validatedFileURL(relativePath: attachment.relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Deletes the entire attachment directory for a permanently deleted note.
    public func deleteNoteDirectory(noteId: UUID) throws {
        let dir = directoryURL(for: noteId)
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
        guard let enumerator = FileManager.default.enumerator(
            at: attachmentsRootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: Set(keys))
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
