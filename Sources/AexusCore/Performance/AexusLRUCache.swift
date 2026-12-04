import Foundation
import os

/// Telemetry snapshot for an AexusLRUCache instance.
public struct AexusCacheStats: Sendable, Equatable {
    public let count: Int
    public let totalCostBytes: Int
    public let maxCount: Int
    public let maxCostBytes: Int
    public let hits: UInt64
    public let misses: UInt64
    public let evictions: UInt64

    public var hitRate: Double {
        let hitCount = Double(hits)
        let total = hitCount + Double(misses)
        guard total > 0 else { return 0.0 }
        return hitCount / total
    }

    public init(
        count: Int,
        totalCostBytes: Int,
        maxCount: Int,
        maxCostBytes: Int,
        hits: UInt64,
        misses: UInt64,
        evictions: UInt64
    ) {
        self.count = count
        self.totalCostBytes = totalCostBytes
        self.maxCount = maxCount
        self.maxCostBytes = maxCostBytes
        self.hits = hits
        self.misses = misses
        self.evictions = evictions
    }
}

/// Keeps retired nodes alive until an enclosing cache coordination lock is released.
struct AexusCacheRetirement {
    private let entries: Any

    fileprivate init(_ entries: Any) {
        self.entries = entries
    }
}

/// Thread-safe LRU with constant-time lookup and list updates.
/// Retained entries stay within both count and byte budgets; bulk eviction is linear in removed entries.
public final class AexusLRUCache<Key: Hashable & Sendable, Value>: @unchecked Sendable {
    private final class Node {
        let key: Key
        let value: Value
        let cost: Int
        var prev: Node?
        var next: Node?

        init(key: Key, value: Value, cost: Int) {
            self.key = key
            self.value = value
            self.cost = cost
        }
    }

    public let maxCount: Int
    public let maxCostBytes: Int

    private let lockPtr: UnsafeMutablePointer<os_unfair_lock>
    private var table: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?
    private var totalCostBytes = 0
    private var hits: UInt64 = 0
    private var misses: UInt64 = 0
    private var evictions: UInt64 = 0

    public init(maxCount: Int = 256, maxCostBytes: Int = 64 * 1024 * 1024) {
        self.maxCount = max(1, maxCount)
        self.maxCostBytes = max(1024, maxCostBytes)
        let ptr = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        ptr.initialize(to: os_unfair_lock())
        self.lockPtr = ptr
        self.table.reserveCapacity(min(512, self.maxCount))
    }

    deinit {
        var cursor = head
        while let current = cursor {
            let next = current.next
            current.prev = nil
            current.next = nil
            cursor = next
        }
        head = nil
        tail = nil
        table.removeAll(keepingCapacity: false)
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
    }

    /// Promotes a hit to the most recently used position.
    public func value(forKey key: Key) -> Value? {
        os_unfair_lock_lock(lockPtr)
        defer { os_unfair_lock_unlock(lockPtr) }
        guard let node = table[key] else {
            misses &+= 1
            return nil
        }
        hits &+= 1
        moveToFront(node)
        return node.value
    }

    /// Oversized values are not retained; replacing a key also retires its old value.
    public func insert(_ value: Value, forKey key: Key, costBytes: Int = 1) {
        let retirement = insertDeferringRetirement(value, forKey: key, costBytes: costBytes)
        withExtendedLifetime(retirement) {}
    }

    func insertDeferringRetirement(
        _ value: Value, forKey key: Key, costBytes: Int
    ) -> AexusCacheRetirement {
        let cost = max(1, costBytes)
        let incoming = cost <= maxCostBytes ? Node(key: key, value: value, cost: cost) : nil
        var retired: [Node] = []

        os_unfair_lock_lock(lockPtr)
        if let previous = table.removeValue(forKey: key) {
            detach(previous)
            totalCostBytes -= previous.cost
            retired.append(previous)
        }

        if let incoming {
            // Subtract before adding so even an Int.max budget cannot overflow.
            while (table.count >= maxCount || totalCostBytes > maxCostBytes - cost),
                  let oldest = tail {
                detach(oldest)
                table.removeValue(forKey: oldest.key)
                totalCostBytes -= oldest.cost
                evictions &+= 1
                retired.append(oldest)
            }
            table[key] = incoming
            insertAtFront(incoming)
            totalCostBytes += cost
        }
        os_unfair_lock_unlock(lockPtr)

        // The caller can retain this token until its own coordination lock is released.
        return AexusCacheRetirement(retired)
    }

    /// Computes misses outside the cache lock.
    public func getOrInsert(
        forKey key: Key,
        costEstimator: (Value) -> Int = { _ in 1 },
        compute: () -> Value?
    ) -> Value? {
        if let cached = value(forKey: key) {
            return cached
        }
        guard let produced = compute() else {
            return nil
        }
        insert(produced, forKey: key, costBytes: costEstimator(produced))
        return produced
    }

    @discardableResult
    public func removeValue(forKey key: Key) -> Value? {
        var removed: Node?
        os_unfair_lock_lock(lockPtr)
        if let node = table.removeValue(forKey: key) {
            detach(node)
            totalCostBytes -= node.cost
            removed = node
        }
        os_unfair_lock_unlock(lockPtr)
        return removed?.value
    }

    /// Evaluates predicates outside the lock against a snapshot of entries.
    /// A replacement published during evaluation is a new entry and survives this removal.
    public func removeValues(where predicate: (Key) -> Bool) {
        let retirement = removeValuesDeferringRetirement(where: predicate)
        withExtendedLifetime(retirement) {}
    }

    func removeValuesDeferringRetirement(where predicate: (Key) -> Bool) -> AexusCacheRetirement {
        os_unfair_lock_lock(lockPtr)
        let snapshot = table.map { (key: $0.key, node: $0.value) }
        os_unfair_lock_unlock(lockPtr)

        let matching = snapshot.filter { predicate($0.key) }
        var removed: [Node] = []
        os_unfair_lock_lock(lockPtr)
        for entry in matching {
            guard let current = table[entry.key], current === entry.node else { continue }
            table.removeValue(forKey: entry.key)
            detach(current)
            totalCostBytes -= current.cost
            removed.append(current)
        }
        os_unfair_lock_unlock(lockPtr)
        return AexusCacheRetirement((snapshot, matching, removed))
    }

    /// Trims to a fraction of the current entry count and byte cost.
    public func trim(toFraction fraction: Double) {
        let retirement = trimDeferringRetirement(toFraction: fraction)
        withExtendedLifetime(retirement) {}
    }

    private func trimDeferringRetirement(toFraction fraction: Double) -> AexusCacheRetirement {
        let clamped = max(0.0, min(1.0, fraction))
        guard clamped < 1.0 else { return AexusCacheRetirement(()) }
        var removed: [Node] = []
        os_unfair_lock_lock(lockPtr)
        let targetCount = Int(Double(table.count) * clamped)
        let targetCost = Int(Double(totalCostBytes) * clamped)
        while (table.count > targetCount || totalCostBytes > targetCost), let oldest = tail {
            detach(oldest)
            table.removeValue(forKey: oldest.key)
            totalCostBytes -= oldest.cost
            evictions &+= 1
            removed.append(oldest)
        }
        os_unfair_lock_unlock(lockPtr)
        return AexusCacheRetirement(removed)
    }

    public func removeAll() {
        trim(toFraction: 0.0)
    }

    public func stats() -> AexusCacheStats {
        os_unfair_lock_lock(lockPtr)
        let snapshot = AexusCacheStats(
            count: table.count,
            totalCostBytes: totalCostBytes,
            maxCount: maxCount,
            maxCostBytes: maxCostBytes,
            hits: hits,
            misses: misses,
            evictions: evictions
        )
        os_unfair_lock_unlock(lockPtr)
        return snapshot
    }

    // Caller holds the lock for all list operations.
    @inline(__always)
    private func insertAtFront(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil { tail = node }
    }

    @inline(__always)
    private func detach(_ node: Node) {
        let previous = node.prev
        let next = node.next
        if let previous {
            previous.next = next
        } else {
            head = next
        }
        if let next {
            next.prev = previous
        } else {
            tail = previous
        }
        node.prev = nil
        node.next = nil
    }

    @inline(__always)
    private func moveToFront(_ node: Node) {
        guard head !== node else { return }
        detach(node)
        insertAtFront(node)
    }
}
