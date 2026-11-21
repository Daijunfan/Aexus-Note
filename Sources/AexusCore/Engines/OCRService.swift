import Foundation
import Vision
import PDFKit
import ImageIO

/// Extracts searchable text from image and PDF attachments via Vision and PDFKit.
public final class OCRService: Sendable {
    public init() {}

    /// Extracts text from an image or PDF attachment stored in `AttachmentStore`.
    public func extractText(for attachment: Attachment, store: AttachmentStore) async -> String? {
        let url = store.fileURL(for: attachment)
        switch attachment.kind {
        case .image, .sketch:
            return await extractText(fromImageURL: url)
        case .pdf:
            return extractText(fromPDFURL: url)
        case .audio, .file:
            return nil
        }
    }

    /// Recognizes text inside an image file using Vision `VNRecognizeTextRequest`.
    public func extractText(fromImageURL url: URL) async -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return await recognizeText(in: cgImage)
    }

    /// Recognizes text inside in-memory image bytes using Vision `VNRecognizeTextRequest`.
    public func extractText(fromImageData data: Data) async -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return await recognizeText(in: cgImage)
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
        var pages: [String] = []
        for idx in 0..<document.pageCount {
            if let text = document.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                pages.append(text)
            }
        }
        let joined = pages.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    private func recognizeText(in cgImage: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let strings = observations.compactMap { $0.topCandidates(1).first?.string }
                    let joined = strings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
