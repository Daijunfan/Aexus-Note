import Foundation
import Vision
import PDFKit
import ImageIO

/// Extracts searchable text from image and PDF attachments via Vision and PDFKit off the main thread.
public final class OCRService: Sendable {
    public init() {}

    /// Recognizes and persists attachment text, refreshing the owning note's search index.
    @discardableResult
    public func indexAttachment(_ attachment: Attachment, in repository: NoteRepository) async throws -> String? {
        guard let text = await extractText(for: attachment, store: repository.attachmentStore)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              try repository.updateAttachmentOCR(id: attachment.id, ocrText: text) else { return nil }
        return text
    }

    /// Extracts text from an image or PDF attachment stored in `AttachmentStore` completely off `@MainActor`.
    public func extractText(for attachment: Attachment, store: AttachmentStore) async -> String? {
        let url = store.fileURL(for: attachment)
        switch attachment.kind {
        case .image, .sketch:
            return await extractText(fromImageURL: url)
        case .pdf:
            return await Task.detached(priority: .userInitiated) { [self] in
                self.extractText(fromPDFURL: url)
            }.value
        case .audio, .file:
            return nil
        }
    }

    /// Recognizes text inside an image file using Vision `VNRecognizeTextRequest`, decoding pixels off the caller's actor.
    public func extractText(fromImageURL url: URL) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
                    continuation.resume(returning: nil)
                    return
                }
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2560
                ]
                guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
                        ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.performVisionOCR(on: cgImage))
            }
        }
    }

    /// Recognizes text inside in-memory image bytes using Vision `VNRecognizeTextRequest` off the caller's actor.
    public func extractText(fromImageData data: Data) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
                guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary),
                      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: Self.performVisionOCR(on: cgImage))
            }
        }
    }

    /// Extracts selectable text from a PDF file on disk via `PDFKit`.
    public func extractText(fromPDFURL url: URL) -> String? {
        guard let document = PDFDocument(url: url) else { return nil }
        return extractText(from: document)
    }

    /// Extracts selectable text from in-memory PDF bytes via `PDFKit`.
    public func extractText(fromPDFData data: Data) -> String? {
        guard let document = PDFDocument(data: data) else { return nil }
        return extractText(from: document)
    }

    private func extractText(from document: PDFDocument) -> String? {
        let count = document.pageCount
        guard count > 0 else { return nil }
        var pages: [String] = []
        pages.reserveCapacity(count)
        for idx in 0..<count {
            if let text = document.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                pages.append(text)
            }
        }
        let joined = pages.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private static func performVisionOCR(in cgImage: CGImage) -> String? {
        performVisionOCR(on: cgImage)
    }

    private static func performVisionOCR(on cgImage: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let observations = request.results ?? []
            let strings = observations.compactMap { $0.topCandidates(1).first?.string }
            let joined = strings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }
}
