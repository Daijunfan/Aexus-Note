import Foundation
import SwiftUI
import AppKit
@preconcurrency import PDFKit

/// UI task identity retains its source until the task is retired, avoiding address reuse.
struct StudyPDFThumbnailRequestID: Equatable {
    let document: PDFDocument?
    let documentId: UUID
    let pageIndex: Int
    let rotation: Int
    let targetSize: CGSize
    let generation: UUID?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.document === rhs.document
            && lhs.documentId == rhs.documentId
            && lhs.pageIndex == rhs.pageIndex
            && lhs.rotation == rhs.rotation
            && lhs.targetSize == rhs.targetSize
            && lhs.generation == rhs.generation
    }
}

@MainActor
public final class StudyPDFThumbnailCache: ObservableObject {
    typealias Renderer = @Sendable (PDFPage, CGSize) async -> NSImage
    public static let shared = StudyPDFThumbnailCache()

    private struct SourceKey: Hashable, Sendable {
        let documentId: UUID
        let instance: ObjectIdentifier
    }

    private final class Source {
        weak var document: PDFDocument?
        let rotation: Int
        var generation = UUID()

        init(document: PDFDocument, rotation: Int) {
            self.document = document
            self.rotation = rotation
        }
    }

    private let cache = NSCache<NSString, NSImage>()
    private let compatibilityKeys = NSCache<NSString, NSString>()
    private let admission: StudyWorkAdmission
    private let renderer: Renderer
    private var sources: [SourceKey: Source] = [:]
    private var latestSources: [UUID: SourceKey] = [:]
    private var inFlight: [String: UUID] = [:]
    @Published public private(set) var revision: Int = 0

    public convenience init() {
        self.init(admission: .shared)
    }

    init(
        admission: StudyWorkAdmission,
        renderer: @escaping Renderer = { page, size in
            page.thumbnail(of: size, for: .cropBox)
        }
    ) {
        self.admission = admission
        self.renderer = renderer
        cache.countLimit = 180
        compatibilityKeys.countLimit = 180
    }

    /// Returns the last completed size variant for the most recently requested source.
    public func cachedImage(documentId: UUID, pageIndex: Int, rotation: Int) -> NSImage? {
        guard let sourceKey = latestSources[documentId],
              let source = sources[sourceKey],
              source.rotation == rotation else { return nil }
        let baseKey = makeBaseKey(
            documentId: documentId, generation: source.generation,
            pageIndex: pageIndex, rotation: rotation
        )
        guard let key = compatibilityKeys.object(forKey: baseKey as NSString) else { return nil }
        return cache.object(forKey: key)
    }

    func cachedImage(
        pdfDocument: PDFDocument?,
        documentId: UUID,
        pageIndex: Int,
        rotation: Int,
        targetSize: CGSize
    ) -> NSImage? {
        guard let pdfDocument else { return nil }
        let sourceKey = SourceKey(documentId: documentId, instance: ObjectIdentifier(pdfDocument))
        guard let source = sources[sourceKey],
              source.document === pdfDocument,
              source.rotation == rotation else { return nil }
        let baseKey = makeBaseKey(
            documentId: documentId, generation: source.generation,
            pageIndex: pageIndex, rotation: rotation
        )
        return cache.object(forKey: makeKey(baseKey: baseKey, targetSize: targetSize) as NSString)
    }

    public func requestThumbnailIfNeeded(
        pdfDocument: PDFDocument?,
        documentId: UUID,
        pageIndex: Int,
        rotation: Int,
        targetSize: CGSize = CGSize(width: 200, height: 268)
    ) {
        guard let pdfDocument, pageIndex >= 0, pageIndex < pdfDocument.pageCount else { return }
        let sourceKey = SourceKey(documentId: documentId, instance: ObjectIdentifier(pdfDocument))
        let source = self.source(for: pdfDocument, key: sourceKey, rotation: rotation)
        latestSources[documentId] = sourceKey
        let generation = source.generation
        let baseKey = makeBaseKey(
            documentId: documentId, generation: generation,
            pageIndex: pageIndex, rotation: rotation
        )
        let key = makeKey(baseKey: baseKey, targetSize: targetSize)
        guard cache.object(forKey: key as NSString) == nil, inFlight[key] == nil else { return }
        guard let page = pdfDocument.page(at: pageIndex) else { return }
        let token = UUID()
        inFlight[key] = token
        let admission = self.admission
        let renderer = self.renderer
        nonisolated(unsafe) let unsafePage = page

        Task { [weak self] in
            // A queued page keeps its source alive through the actual worker lifetime.
            defer { withExtendedLifetime(pdfDocument) {} }
            await admission.run(kind: .pdf, priority: .userInitiated) { [weak self] in
                let stillRequested = await MainActor.run { [weak self] in
                    self?.inFlight[key] == token
                }
                guard stillRequested else { return }
                let rendered = await renderer(unsafePage, targetSize)
                await MainActor.run { [weak self] in
                    guard let self, self.inFlight[key] == token else { return }
                    self.inFlight.removeValue(forKey: key)
                    guard self.sources[sourceKey]?.generation == generation else { return }
                    self.cache.setObject(rendered, forKey: key as NSString)
                    self.compatibilityKeys.setObject(key as NSString, forKey: baseKey as NSString)
                    self.revision &+= 1
                }
            }
        }
    }

    public func invalidate(documentId: UUID) {
        for (key, source) in sources where key.documentId == documentId {
            source.generation = UUID()
        }
        retireRequests(documentId: documentId)
        revision &+= 1
    }

    func generation(pdfDocument: PDFDocument?, documentId: UUID) -> UUID? {
        guard let pdfDocument else { return nil }
        let key = SourceKey(documentId: documentId, instance: ObjectIdentifier(pdfDocument))
        guard let source = sources[key], source.document === pdfDocument else { return nil }
        return source.generation
    }
    var pendingRequestCount: Int { inFlight.count }

    private func source(for document: PDFDocument, key: SourceKey, rotation: Int) -> Source {
        if let current = sources[key] {
            if current.document === document, current.rotation == rotation { return current }
            retireRequests(documentId: key.documentId, generation: current.generation)
        }
        sources = sources.filter { $0.value.document != nil }
        latestSources = latestSources.filter { sources[$0.value] != nil }
        let current = Source(document: document, rotation: rotation)
        sources[key] = current
        return current
    }

    private func retireRequests(documentId: UUID, generation: UUID? = nil) {
        var prefix = documentId.uuidString + ":"
        if let generation { prefix += generation.uuidString + ":" }
        inFlight = inFlight.filter { !$0.key.hasPrefix(prefix) }
    }

    private func makeBaseKey(documentId: UUID, generation: UUID, pageIndex: Int, rotation: Int) -> String {
        "\(documentId.uuidString):\(generation.uuidString):\(pageIndex):\(rotation)"
    }

    private func makeKey(baseKey: String, targetSize: CGSize) -> String {
        "\(baseKey):\(targetSize.width):\(targetSize.height)"
    }
}
