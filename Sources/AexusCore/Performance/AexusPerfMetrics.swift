import Foundation
import os

/// High-frequency engine and storage subsystems tracked for 120fps latency budgets (<8.33ms frame budget, <5ms FTS5 target).
public enum AexusPerfSubsystem: String, CaseIterable, Hashable, Sendable {
    case ftsSearch = "fts_search"
    case substringSearch = "substring_search"
    case noteSave = "note_save"
    case noteBatchFetch = "note_batch_fetch"
    case smartFolderEval = "smart_folder_eval"
    case linkParse = "link_parse"
    case thumbnailDecode = "thumbnail_decode"
    case pdfPreview = "pdf_preview"
    case svgPreview = "svg_preview"
    case formulaRender = "formula_render"
    case crossLinkResolve = "cross_link_resolve"
    case studyQuery = "study_query"
    case mindMapQuery = "mindmap_query"
    case workspaceQuery = "workspace_query"
}

/// Point-in-time rolling latency percentiles and counters for a single subsystem.
public struct AexusPerfSnapshot: Sendable, Equatable {
    public let subsystem: AexusPerfSubsystem
    public let sampleCount: Int
    public let totalCount: UInt64
    public let lastMs: Double
    public let meanMs: Double
    public let p50Ms: Double
    public let p95Ms: Double
    public let maxMs: Double

    public init(
        subsystem: AexusPerfSubsystem,
        sampleCount: Int,
        totalCount: UInt64,
        lastMs: Double,
        meanMs: Double,
        p50Ms: Double,
        p95Ms: Double,
        maxMs: Double
    ) {
        self.subsystem = subsystem
        self.sampleCount = sampleCount
        self.totalCount = totalCount
        self.lastMs = lastMs
        self.meanMs = meanMs
        self.p50Ms = p50Ms
        self.p95Ms = p95Ms
        self.maxMs = maxMs
    }
}

/// Lock-protected fixed-ring-buffer latency tracker + Instruments `OSSignposter` bridge.
/// Designed for sub-100ns recording overhead with zero steady-state heap allocations on hot paths.
public final class AexusPerfMetrics: @unchecked Sendable {
    public static let shared = AexusPerfMetrics()

    private struct RingBucket {
        static let capacity = 128
        var samples: [Double] = Array(repeating: 0.0, count: RingBucket.capacity)
        var writeIndex: Int = 0
        var filledCount: Int = 0
        var totalCount: UInt64 = 0
        var lastMs: Double = 0.0
        var maxMs: Double = 0.0

        mutating func append(_ ms: Double) {
            let clamped = ms.isFinite ? max(0.0, ms) : 0.0
            samples[writeIndex] = clamped
            writeIndex = (writeIndex + 1) & (Self.capacity - 1)
            if filledCount < Self.capacity {
                filledCount += 1
            }
            totalCount &+= 1
            lastMs = clamped
            if clamped > maxMs {
                maxMs = clamped
            }
        }

        func snapshot(for subsystem: AexusPerfSubsystem) -> AexusPerfSnapshot {
            guard filledCount > 0 else {
                return AexusPerfSnapshot(
                    subsystem: subsystem,
                    sampleCount: 0,
                    totalCount: 0,
                    lastMs: 0,
                    meanMs: 0,
                    p50Ms: 0,
                    p95Ms: 0,
                    maxMs: 0
                )
            }
            var active = Array(samples.prefix(filledCount))
            active.sort()
            let sum = active.reduce(0.0, +)
            let mean = sum / Double(filledCount)
            let p50Idx = min(filledCount - 1, max(0, (filledCount - 1) * 50 / 100))
            let p95Idx = min(filledCount - 1, max(0, (filledCount - 1) * 95 / 100))
            return AexusPerfSnapshot(
                subsystem: subsystem,
                sampleCount: filledCount,
                totalCount: totalCount,
                lastMs: lastMs,
                meanMs: mean,
                p50Ms: active[p50Idx],
                p95Ms: active[p95Idx],
                maxMs: maxMs
            )
        }
    }

    private let lockPtr: UnsafeMutablePointer<os_unfair_lock>
    private var buckets: [RingBucket]
    private let signposter = OSSignposter(subsystem: "com.aexus.notes.perf", category: "Performance")
    private var storedSignpostsEnabled = false

    public var signpostsEnabled: Bool {
        get {
            os_unfair_lock_lock(lockPtr)
            defer { os_unfair_lock_unlock(lockPtr) }
            return storedSignpostsEnabled
        }
        set {
            os_unfair_lock_lock(lockPtr)
            storedSignpostsEnabled = newValue
            os_unfair_lock_unlock(lockPtr)
        }
    }

    @inline(__always)
    private static func bucketIndex(for subsystem: AexusPerfSubsystem) -> Int {
        switch subsystem {
        case .ftsSearch: return 0
        case .substringSearch: return 1
        case .noteSave: return 2
        case .noteBatchFetch: return 3
        case .smartFolderEval: return 4
        case .linkParse: return 5
        case .thumbnailDecode: return 6
        case .pdfPreview: return 7
        case .svgPreview: return 8
        case .formulaRender: return 9
        case .crossLinkResolve: return 10
        case .studyQuery: return 11
        case .mindMapQuery: return 12
        case .workspaceQuery: return 13
        }
    }

    public init() {
        let ptr = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        ptr.initialize(to: os_unfair_lock())
        self.lockPtr = ptr
        self.buckets = Array(repeating: RingBucket(), count: AexusPerfSubsystem.allCases.count)
    }

    deinit {
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    /// Measures synchronous execution latency in milliseconds and records into the subsystem's ring buffer.
    @inline(__always)
    public func measure<T>(_ subsystem: AexusPerfSubsystem, _ work: () throws -> T) rethrows -> T {
        let startNs = DispatchTime.now().uptimeNanoseconds
        let signpostState: OSSignpostIntervalState? = signpostsEnabled
            ? signposter.beginInterval("AexusOp", id: signposter.makeSignpostID(), "\(subsystem.rawValue, privacy: .public)")
            : nil
        defer {
            if let signpostState {
                signposter.endInterval("AexusOp", signpostState)
            }
            let elapsedNs = DispatchTime.now().uptimeNanoseconds &- startNs
            let ms = Double(elapsedNs) / 1_000_000.0
            record(subsystem, durationMs: ms)
        }
        return try work()
    }

    /// Measures asynchronous execution latency in milliseconds and records into the subsystem's ring buffer.
    public func measureAsync<T>(_ subsystem: AexusPerfSubsystem, _ work: () async throws -> T) async rethrows -> T {
        let startNs = DispatchTime.now().uptimeNanoseconds
        defer {
            let elapsedNs = DispatchTime.now().uptimeNanoseconds &- startNs
            let ms = Double(elapsedNs) / 1_000_000.0
            record(subsystem, durationMs: ms)
        }
        return try await work()
    }

    /// Directly records a measured duration in milliseconds.
    public func record(_ subsystem: AexusPerfSubsystem, durationMs: Double) {
        let idx = Self.bucketIndex(for: subsystem)
        os_unfair_lock_lock(lockPtr)
        buckets[idx].append(durationMs)
        os_unfair_lock_unlock(lockPtr)
    }

    /// Returns latency percentiles and call count for `subsystem`.
    public func snapshot(for subsystem: AexusPerfSubsystem) -> AexusPerfSnapshot {
        let idx = Self.bucketIndex(for: subsystem)
        os_unfair_lock_lock(lockPtr)
        let bucket = buckets[idx]
        os_unfair_lock_unlock(lockPtr)
        return bucket.snapshot(for: subsystem)
    }

    /// Returns snapshots across all registered subsystems.
    public func allSnapshots() -> [AexusPerfSnapshot] {
        os_unfair_lock_lock(lockPtr)
        let copy = buckets
        os_unfair_lock_unlock(lockPtr)
        return AexusPerfSubsystem.allCases.map { sub in
            copy[Self.bucketIndex(for: sub)].snapshot(for: sub)
        }
    }

    /// Resets all collected latency samples and counters.
    public func reset() {
        os_unfair_lock_lock(lockPtr)
        for idx in buckets.indices {
            buckets[idx] = RingBucket()
        }
        os_unfair_lock_unlock(lockPtr)
    }
}
