import Foundation

/// Supported binary/media attachment categories.
public enum AttachmentKind: String, Codable, CaseIterable, Hashable, Sendable {
    case image
    case pdf
    case audio
    case sketch
    case file

    public var displayName: String {
        switch self {
        case .image: return "Image"
        case .pdf: return "PDF"
        case .audio: return "Audio"
        case .sketch: return "Sketch"
        case .file: return "File"
        }
    }
}

/// Metadata record for a file attachment stored in `AttachmentStore`.
public struct Attachment: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var noteId: UUID
    public var kind: AttachmentKind
    public var filename: String
    public var mimeType: String
    public var utTypeIdentifier: String?
    public var byteSize: Int64
    public var relativePath: String
    public var ocrText: String?
    public var createdAt: Date

    public func matchesSearch(_ query: String, noteTitle: String?) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty
            || filename.localizedCaseInsensitiveContains(needle)
            || mimeType.localizedCaseInsensitiveContains(needle)
            || ocrText?.localizedCaseInsensitiveContains(needle) == true
            || noteTitle?.localizedCaseInsensitiveContains(needle) == true
    }

    public init(
        id: UUID = UUID(),
        noteId: UUID,
        kind: AttachmentKind,
        filename: String,
        mimeType: String,
        utTypeIdentifier: String? = nil,
        byteSize: Int64,
        relativePath: String,
        ocrText: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.noteId = noteId
        self.kind = kind
        self.filename = filename
        self.mimeType = mimeType
        self.utTypeIdentifier = utTypeIdentifier
        self.byteSize = byteSize
        self.relativePath = relativePath
        self.ocrText = ocrText
        self.createdAt = createdAt
    }
}
