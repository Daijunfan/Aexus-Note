import Foundation

/// Thread-safe cross-process WAL synchronization coordinator using `DistributedNotificationCenter`
/// and SQLite `PRAGMA data_version` change detection.
public final class DatabaseSyncCoordinator: @unchecked Sendable {
    public static let databaseDidMutateNotification = Notification.Name("com.aexus.notes.databaseDidMutate")
    public static let shared = DatabaseSyncCoordinator()

    /// Tracks the last observed `PRAGMA data_version` per database path under an `NSLock`.
    public final class DataVersionTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var lastSeenVersions: [String: Int] = [:]

        public init() {}

        public func lastSeenVersion(forDatabasePath path: String) -> Int? {
            let key = DatabaseSyncCoordinator.normalizePath(path)
            lock.lock()
            defer { lock.unlock() }
            return lastSeenVersions[key]
        }

        @discardableResult
        public func recordVersion(_ version: Int, forDatabasePath path: String) -> Bool {
            let key = DatabaseSyncCoordinator.normalizePath(path)
            lock.lock()
            defer { lock.unlock() }
            if let previous = lastSeenVersions[key] {
                if previous != version {
                    lastSeenVersions[key] = version
                    return true
                }
                return false
            } else {
                lastSeenVersions[key] = version
                return false
            }
        }

        public func reset(forDatabasePath path: String? = nil) {
            lock.lock()
            defer { lock.unlock() }
            if let path {
                lastSeenVersions.removeValue(forKey: DatabaseSyncCoordinator.normalizePath(path))
            } else {
                lastSeenVersions.removeAll()
            }
        }
    }

    private let tracker = DataVersionTracker()

    public init() {}

    private static let pathCacheLock = NSLock()
    private static var normalizedPathCache: [String: String] = [:]

    public static func normalizePath(_ rawPath: String) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed == ":memory:" || trimmed.contains(":memory:") {
            return ":memory:"
        }
        pathCacheLock.lock()
        if let cached = normalizedPathCache[trimmed] {
            pathCacheLock.unlock()
            return cached
        }
        pathCacheLock.unlock()

        let resolved = URL(fileURLWithPath: trimmed).standardizedFileURL.resolvingSymlinksInPath().path
        pathCacheLock.lock()
        if normalizedPathCache.count >= 128 {
            normalizedPathCache.removeAll(keepingCapacity: true)
        }
        normalizedPathCache[trimmed] = resolved
        pathCacheLock.unlock()
        return resolved
    }

    /// Broadcasts a database mutation notification across processes via `DistributedNotificationCenter`.
    public func postMutation(dbPath: String, entity: String) {
        let standardized = Self.normalizePath(dbPath)
        let pid = ProcessInfo.processInfo.processIdentifier
        let info: [AnyHashable: Any] = [
            "pid": NSNumber(value: pid),
            "dbPath": standardized,
            "entity": entity
        ]
        DistributedNotificationCenter.default().postNotificationName(
            Self.databaseDidMutateNotification,
            object: nil,
            userInfo: info,
            deliverImmediately: true
        )
    }

    /// Observes cross-process database mutation notifications for a specific database file path,
    /// filtering out events emitted by the current process or targeting other databases.
    @discardableResult
    public func observeMutations(
        forDatabasePath dbPath: String,
        onMutation: @escaping @Sendable (_ entity: String, _ senderPID: Int32) -> Void
    ) -> NSObjectProtocol {
        let expectedPath = Self.normalizePath(dbPath)
        let currentPID = ProcessInfo.processInfo.processIdentifier

        return DistributedNotificationCenter.default().addObserver(
            forName: Self.databaseDidMutateNotification,
            object: nil,
            queue: nil
        ) { notification in
            guard let userInfo = notification.userInfo else { return }
            let senderPID = (userInfo["pid"] as? NSNumber)?.int32Value ?? (userInfo["pid"] as? Int32) ?? 0
            if senderPID != 0 && senderPID == currentPID {
                return
            }
            if let rawPath = userInfo["dbPath"] as? String {
                let incomingPath = Self.normalizePath(rawPath)
                if !expectedPath.isEmpty && !incomingPath.isEmpty && incomingPath != expectedPath {
                    return
                }
            }
            let entity = (userInfo["entity"] as? String) ?? "unknown"
            onMutation(entity, senderPID)
        }
    }

    /// Unregisters an observer token previously returned by `observeMutations(forDatabasePath:onMutation:)`.
    public func removeObserver(_ token: NSObjectProtocol) {
        DistributedNotificationCenter.default().removeObserver(token)
    }

    /// Reads the current `PRAGMA data_version` from `database`.
    public func currentDataVersion(on database: DatabaseManager) throws -> Int {
        try database.dataVersion()
    }

    /// Checks `PRAGMA data_version` on `database` and returns `true` when an external process
    /// committed a mutation since the previous check on the same database connection/path.
    @discardableResult
    public func consumeExternalMutationIfNeeded(on database: DatabaseManager) throws -> Bool {
        let version = try database.dataVersion()
        return tracker.recordVersion(version, forDatabasePath: database.databaseURL.path)
    }

    /// Seeds the baseline `PRAGMA data_version` without triggering a change event.
    public func seedDataVersion(on database: DatabaseManager) throws {
        let version = try database.dataVersion()
        _ = tracker.recordVersion(version, forDatabasePath: database.databaseURL.path)
    }

    public func resetTracking(forDatabasePath path: String? = nil) {
        tracker.reset(forDatabasePath: path)
    }
}
