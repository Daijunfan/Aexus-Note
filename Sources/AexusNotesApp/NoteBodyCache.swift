import Foundation
import AexusCore

/// Real loaded Notes only. Cache misses and eviction never change catalog or draft authority.
@MainActor
final class NoteBodyCache {
    struct Statistics: Equatable, Sendable {
        let cachedCount: Int
        let pinnedCount: Int
        let unpinnedCount: Int
        let requestedPinCount: Int
        let logicalBytes: Int
        let pinnedLogicalBytes: Int
        let maxCount: Int
        let maxLogicalBytes: Int
        let logicalBytesAreSaturated: Bool
        let pinnedLogicalBytesAreSaturated: Bool
        let isOverBudget: Bool
        let hits: UInt64
        let misses: UInt64
        let evictions: UInt64
        let unretainedInserts: UInt64

        var pinnedExceedsBudget: Bool {
            pinnedCount > maxCount
                || pinnedLogicalBytesAreSaturated
                || pinnedLogicalBytes > maxLogicalBytes
        }
    }

    private final class Entry {
        let note: Note
        let logicalBytes: Int
        var previous: UUID?
        var next: UUID?
        var isLinked = false

        init(note: Note, logicalBytes: Int) {
            self.note = note
            self.logicalBytes = logicalBytes
        }
    }

    let maxCount: Int
    let maxLogicalBytes: Int

    private var entries: [UUID: Entry] = [:]
    // These are explicit lifetime pins, unrelated to Note.isPinned.
    private var pinnedIDs: Set<UUID> = []
    private var mostRecent: UUID?
    private var leastRecent: UUID?
    private var totalLogicalBytes = 0
    private var totalCostIsSaturated = false
    private var hits: UInt64 = 0
    private var misses: UInt64 = 0
    private var evictions: UInt64 = 0
    private var unretainedInserts: UInt64 = 0

    init(maxCount: Int = 64, maxLogicalBytes: Int = 32 * 1024 * 1024) {
        self.maxCount = max(0, maxCount)
        self.maxLogicalBytes = max(0, maxLogicalBytes)
        entries.reserveCapacity(min(512, self.maxCount))
    }

    func value(for id: UUID) -> Note? {
        guard let entry = entries[id] else {
            misses &+= 1
            return nil
        }
        hits &+= 1
        if !pinnedIDs.contains(id), mostRecent != id {
            detach(entry)
            prepend(entry)
        }
        return entry.note
    }

    /// Pure memory lookup, without changing recency or telemetry.
    func peek(for id: UUID) -> Note? {
        entries[id]?.note
    }

    /// False means the supplied real Note was not retained, never that it does not exist.
    @discardableResult
    func insert(_ note: Note) -> Bool {
        let cost = max(1, NotePayloadCost.note(note))
        _ = removeEntry(for: note.id, eviction: false)

        if !pinnedIDs.contains(note.id),
           (maxCount == 0 || cost > maxLogicalBytes || cost == Int.max) {
            unretainedInserts &+= 1
            return false
        }

        let entry = Entry(note: note, logicalBytes: cost)
        entries[note.id] = entry
        addCost(cost)
        if !pinnedIDs.contains(note.id) { prepend(entry) }
        trimToBudget()
        let retained = entries[note.id] != nil
        if !retained { unretainedInserts &+= 1 }
        return retained
    }

    /// Uncached IDs may be pinned in advance. Pinning never initiates a load.
    func setPinnedIDs(_ ids: Set<UUID>) {
        guard ids != pinnedIDs else { return }
        let newlyPinned = ids.subtracting(pinnedIDs)
        let newlyUnpinned = pinnedIDs.subtracting(ids)
        for id in newlyPinned {
            if let entry = entries[id] { detach(entry) }
        }
        pinnedIDs = ids

        // Releasing a lifetime pin counts as recent use; UUID order resolves batch ties.
        for id in newlyUnpinned.sorted(by: { $0.uuidString < $1.uuidString }) {
            if let entry = entries[id] { prepend(entry) }
        }
        trimToBudget()
    }

    /// Explicit invalidation also removes pinned entries, but preserves their pin registration.
    @discardableResult
    func removeValue(for id: UUID) -> Note? {
        removeEntry(for: id, eviction: false)
    }

    func removeAll(keepingPinIDs: Bool = true) {
        entries.removeAll(keepingCapacity: false)
        mostRecent = nil
        leastRecent = nil
        totalLogicalBytes = 0
        totalCostIsSaturated = false
        if !keepingPinIDs { pinnedIDs.removeAll() }
    }

    /// Pins survive pressure; when only pins remain, statistics reports any excess.
    func trimToBudget() {
        while isOverBudget, let oldest = leastRecent {
            guard entries[oldest] != nil else { break }
            _ = removeEntry(for: oldest, eviction: true)
        }
    }

    var statistics: Statistics {
        var pinnedCount = 0
        var pinnedBytes = 0
        var pinnedSaturated = false
        for (id, entry) in entries where pinnedIDs.contains(id) {
            pinnedCount += 1
            guard !pinnedSaturated else { continue }
            let (sum, overflow) = pinnedBytes.addingReportingOverflow(entry.logicalBytes)
            if overflow || entry.logicalBytes == Int.max {
                pinnedBytes = Int.max
                pinnedSaturated = true
            } else {
                pinnedBytes = sum
            }
        }
        return Statistics(
            cachedCount: entries.count,
            pinnedCount: pinnedCount,
            unpinnedCount: entries.count - pinnedCount,
            requestedPinCount: pinnedIDs.count,
            logicalBytes: totalLogicalBytes,
            pinnedLogicalBytes: pinnedBytes,
            maxCount: maxCount,
            maxLogicalBytes: maxLogicalBytes,
            logicalBytesAreSaturated: totalCostIsSaturated,
            pinnedLogicalBytesAreSaturated: pinnedSaturated,
            isOverBudget: isOverBudget,
            hits: hits,
            misses: misses,
            evictions: evictions,
            unretainedInserts: unretainedInserts
        )
    }

    private var isOverBudget: Bool {
        entries.count > maxCount
            || totalCostIsSaturated
            || totalLogicalBytes > maxLogicalBytes
    }

    private func addCost(_ cost: Int) {
        guard !totalCostIsSaturated else { return }
        let (sum, overflow) = totalLogicalBytes.addingReportingOverflow(cost)
        if overflow || cost == Int.max {
            totalLogicalBytes = Int.max
            totalCostIsSaturated = true
        } else {
            totalLogicalBytes = sum
        }
    }

    private func recomputeCostAfterSaturation() {
        totalLogicalBytes = 0
        totalCostIsSaturated = false
        for entry in entries.values {
            addCost(entry.logicalBytes)
            if totalCostIsSaturated { break }
        }
    }

    @discardableResult
    private func removeEntry(for id: UUID, eviction: Bool) -> Note? {
        guard let entry = entries[id] else { return nil }
        detach(entry)
        entries.removeValue(forKey: id)
        if totalCostIsSaturated {
            recomputeCostAfterSaturation()
        } else {
            totalLogicalBytes -= entry.logicalBytes
        }
        if eviction { evictions &+= 1 }
        return entry.note
    }

    private func prepend(_ entry: Entry) {
        guard !entry.isLinked else { return }
        entry.previous = nil
        entry.next = mostRecent
        if let mostRecent { entries[mostRecent]?.previous = entry.note.id }
        mostRecent = entry.note.id
        if leastRecent == nil { leastRecent = entry.note.id }
        entry.isLinked = true
    }

    private func detach(_ entry: Entry) {
        guard entry.isLinked else { return }
        if let previous = entry.previous {
            entries[previous]?.next = entry.next
        } else {
            mostRecent = entry.next
        }
        if let next = entry.next {
            entries[next]?.previous = entry.previous
        } else {
            leastRecent = entry.previous
        }
        entry.previous = nil
        entry.next = nil
        entry.isLinked = false
    }
}
