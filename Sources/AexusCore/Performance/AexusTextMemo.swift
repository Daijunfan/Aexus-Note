import Foundation

/// Bounded memoization for pure text transforms. Equality includes the original UTF-8 bytes.
struct AexusTextMemo<Value: Sendable>: Sendable {
    private let cache: AexusLRUCache<Data, Value>
    private let maxInputBytes: Int

    init(maxCount: Int, maxCostBytes: Int, maxInputBytes: Int = 64 * 1024) {
        cache = AexusLRUCache(maxCount: maxCount, maxCostBytes: maxCostBytes)
        self.maxInputBytes = max(0, maxInputBytes)
    }

    func value(
        for text: String,
        costEstimator: (Value) -> Int,
        compute: () throws -> Value
    ) rethrows -> Value {
        guard text.utf8.count <= maxInputBytes else { return try compute() }
        let key = Data(text.utf8)
        if let cached = cache.value(forKey: key) { return cached }
        let result = try compute()
        let (payloadCost, payloadOverflow) = key.count.addingReportingOverflow(max(0, costEstimator(result)))
        let (retainedCost, overheadOverflow) = payloadCost.addingReportingOverflow(64)
        cache.insert(
            result, forKey: key,
            costBytes: payloadOverflow || overheadOverflow ? Int.max : retainedCost
        )
        return result
    }
}
