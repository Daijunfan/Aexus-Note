import Foundation
import AppKit
import Combine
import AexusCore

/// Live presentations share their output independently of warm-cache retention.
@MainActor
final class StudySnapshotImageSource: ObservableObject {
    let path: String
    @Published private(set) var image: NSImage?

    fileprivate init(path: String, image: NSImage?) {
        self.path = path
        self.image = image
    }

    fileprivate func replaceImage(_ nextImage: NSImage?) {
        guard image !== nextImage else { return }
        image = nextImage
    }
}

@MainActor
public final class StudySnapshotImageCache: ObservableObject {
    public static let shared = StudySnapshotImageCache()

    private struct WeakSource {
        weak var value: StudySnapshotImageSource?
    }

    private struct Request {
        let jobID: UUID
        var generation: UUID
    }

    private let retainedImages: AexusLRUCache<String, NSImage>
    private let admission: StudyWorkAdmission
    private let backgroundLoader: @Sendable (String) async -> NSImage?
    private var sources: [String: WeakSource] = [:]
    private var requests: [String: Request] = [:]
    private var registryAccessesUntilSweep = 32

    @Published public private(set) var revision: Int = 0

    init(
        maxCount: Int = 96,
        maxCostBytes: Int = 128 * 1024 * 1024,
        admission: StudyWorkAdmission = .shared,
        backgroundLoader: @escaping @Sendable (String) async -> NSImage? = {
            NSImage(contentsOfFile: $0)
        }
    ) {
        retainedImages = AexusLRUCache(maxCount: maxCount, maxCostBytes: maxCostBytes)
        self.admission = admission
        self.backgroundLoader = backgroundLoader
    }

    /// Creates no I/O and never publishes while a body looks up its source.
    func source(forPath path: String) -> StudySnapshotImageSource {
        pruneDeadSources()
        if let source = sources[path]?.value { return source }
        let source = StudySnapshotImageSource(path: path, image: cachedImage(atPath: path))
        sources[path] = WeakSource(value: source)
        return source
    }

    public func cachedImage(atPath path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let source = sources[path]?.value {
            if let image = source.image { return image }
        } else {
            sources.removeValue(forKey: path)
        }
        return retainedImages.value(forKey: path)
    }

    public func preloadIfNeeded(atPath path: String) {
        guard !path.isEmpty,
              cachedImage(atPath: path) == nil,
              requests[path] == nil else { return }

        let jobID = UUID()
        requests[path] = Request(jobID: jobID, generation: UUID())
        let admission = self.admission
        let loader = self.backgroundLoader

        Task { [weak self] in
            await admission.run(kind: .snapshot, priority: .utility) { [weak self] in
                // A queued request uses the latest generation without adding another job.
                let generation: UUID? = await MainActor.run { [weak self] in
                    self?.generationForJob(path: path, jobID: jobID)
                }
                guard let generation else { return }
                let loaded = await loader(path)
                let costBytes = loaded.map { StudyImageMemoryCost.estimate(image: $0) } ?? 0
                await MainActor.run { [weak self] in
                    self?.finishJob(
                        path: path,
                        jobID: jobID,
                        generation: generation,
                        image: loaded,
                        costBytes: costBytes
                    )
                }
            }
        }
    }

    /// Synchronous compatibility API for non-scrolling inspector/export callers.
    public func image(atPath path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let cached = cachedImage(atPath: path) { return cached }
        guard let loaded = NSImage(contentsOfFile: path) else { return nil }
        requests.removeValue(forKey: path)
        install(loaded, atPath: path, costBytes: StudyImageMemoryCost.estimate(image: loaded))
        // Synchronous loads keep their existing public revision behavior.
        return loaded
    }

    public func invalidate(path: String) {
        guard !path.isEmpty else { return }
        if var request = requests[path] {
            request.generation = UUID()
            requests[path] = request
        }
        retainedImages.removeValue(forKey: path)
        let source = sources[path]?.value
        source?.replaceImage(nil)
        if source != nil, requests[path] == nil {
            preloadIfNeeded(atPath: path)
        }
        pruneDeadSources()
    }

    func retentionStats() -> AexusCacheStats { retainedImages.stats() }
    var registeredSourceCount: Int { sources.count }
    var pendingRequestCount: Int { requests.count }

    private func generationForJob(path: String, jobID: UUID) -> UUID? {
        guard let request = requests[path], request.jobID == jobID else { return nil }
        return request.generation
    }

    private func finishJob(
        path: String,
        jobID: UUID,
        generation: UUID,
        image: NSImage?,
        costBytes: Int
    ) {
        guard let request = requests[path], request.jobID == jobID else { return }
        requests.removeValue(forKey: path)
        guard request.generation == generation else {
            // Re-enter the fair queue instead of decoding again while holding this permit.
            preloadIfNeeded(atPath: path)
            return
        }
        guard let image else {
            pruneDeadSources()
            return
        }
        install(image, atPath: path, costBytes: costBytes)
        revision &+= 1
        pruneDeadSources()
    }

    private func install(_ image: NSImage, atPath path: String, costBytes: Int) {
        retainedImages.insert(image, forKey: path, costBytes: costBytes)
        // Oversized images still reach live consumers even when not retained.
        if let source = sources[path]?.value {
            source.replaceImage(image)
        } else {
            sources.removeValue(forKey: path)
        }
    }

    private func pruneDeadSources() {
        registryAccessesUntilSweep -= 1
        guard registryAccessesUntilSweep == 0 else { return }
        sources = sources.filter { $0.value.value != nil }
        // Scale the interval with live entries instead of repeatedly scanning a growing set.
        registryAccessesUntilSweep = max(32, sources.count / 2)
    }
}
