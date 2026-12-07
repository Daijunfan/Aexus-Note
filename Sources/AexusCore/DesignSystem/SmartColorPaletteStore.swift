import Foundation
import Combine

// MARK: - Smart Color Palette Kind & Swatch Model

public enum SmartColorPaletteKind: String, Codable, CaseIterable, Sendable {
    case textColor
    case highlight
}

/// A single color swatch tracked by `SmartColorPaletteStore`, supporting
/// frecency-based smart promotion, user pinning, and drag-to-reorder persistence.
public struct SmartColorSwatch: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { hex }
    /// Normalized uppercase `#RRGGBB` hex string.
    public let hex: String
    public var name: String
    public var isPinned: Bool
    /// Explicit drag-reorder slot when the user manually reorders swatches.
    public var manualOrder: Int?
    public var useCount: Int
    public var lastUsedAt: Date?
    public var isCustom: Bool

    public init(
        hex: String,
        name: String,
        isPinned: Bool = false,
        manualOrder: Int? = nil,
        useCount: Int = 0,
        lastUsedAt: Date? = nil,
        isCustom: Bool = false
    ) {
        self.hex = SmartColorPaletteStore.normalizeHex(hex)
        self.name = name
        self.isPinned = isPinned
        self.manualOrder = manualOrder
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
        self.isCustom = isCustom
    }

    /// Computes exponential-decay frecency score (7-day half-life + 1-hour recency boost).
    public func frecencyScore(now: Date = Date()) -> Double {
        guard useCount > 0, let lastUsedAt else { return 0 }
        let elapsed = max(0, now.timeIntervalSince(lastUsedAt))
        let sevenDays: Double = 7 * 24 * 3600
        let oneHour: Double = 3600
        let longTerm = Double(useCount) * pow(0.5, elapsed / sevenDays)
        let recentBoost = 2.0 * pow(0.5, elapsed / oneHour)
        return longTerm + recentBoost
    }
}

// MARK: - Smart Color Palette Store (Frecency + Pin + Drag Reorder + Universal Custom Colors)

/// Shared commercial-grade color palette engine powering both Apple Notes and Notion Block Pages:
/// - **Smart Frecency Algorithm**: Frequently & recently used colors (including custom colors from the universal rainbow picker) automatically stay promoted.
/// - **Pinning**: Users can right-click / Option-click any swatch to pin/unpin it to the front.
/// - **Drag-to-Reorder**: Users can drag swatches horizontally to customize exact ordering, persisted across launches.
@MainActor
public final class SmartColorPaletteStore: ObservableObject {
    public static let shared = SmartColorPaletteStore()

    @Published public private(set) var textSwatches: [SmartColorSwatch] = []
    @Published public private(set) var highlightSwatches: [SmartColorSwatch] = []

    /// Maximum number of inline dots displayed in the compact horizontal menu strip (excluding Reset & Rainbow wheel).
    public let maxVisibleStripCount: Int = 10

    private let userDefaults: UserDefaults
    private let textStorageKey: String
    private let highlightStorageKey: String

    public static let defaultTextSwatches: [SmartColorSwatch] = [
        SmartColorSwatch(hex: "#E53935", name: "Crimson Red"),
        SmartColorSwatch(hex: "#F4511E", name: "Coral Orange"),
        SmartColorSwatch(hex: "#D97706", name: "Amber Gold"),
        SmartColorSwatch(hex: "#16A34A", name: "Emerald Green"),
        SmartColorSwatch(hex: "#0D9488", name: "Teal"),
        SmartColorSwatch(hex: "#2563EB", name: "Cobalt Blue"),
        SmartColorSwatch(hex: "#4F46E5", name: "Indigo"),
        SmartColorSwatch(hex: "#9333EA", name: "Royal Purple"),
        SmartColorSwatch(hex: "#E11D48", name: "Rose Pink"),
        SmartColorSwatch(hex: "#52525B", name: "Graphite")
    ]

    public static let defaultHighlightSwatches: [SmartColorSwatch] = [
        SmartColorSwatch(hex: "#FEF08A", name: "Yellow"),
        SmartColorSwatch(hex: "#BBF7D0", name: "Green"),
        SmartColorSwatch(hex: "#BFDBFE", name: "Blue"),
        SmartColorSwatch(hex: "#FBCFE8", name: "Pink"),
        SmartColorSwatch(hex: "#E9D5FF", name: "Purple"),
        SmartColorSwatch(hex: "#FED7AA", name: "Orange"),
        SmartColorSwatch(hex: "#FECACA", name: "Red"),
        SmartColorSwatch(hex: "#E4E4E7", name: "Gray")
    ]

    public init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = "aexus.smartColorPalette.v1"
    ) {
        self.userDefaults = userDefaults
        self.textStorageKey = "\(keyPrefix).text"
        self.highlightStorageKey = "\(keyPrefix).highlight"
        load()
    }

    // MARK: - Public Query API

    public func swatches(for kind: SmartColorPaletteKind) -> [SmartColorSwatch] {
        switch kind {
        case .textColor: return textSwatches
        case .highlight: return highlightSwatches
        }
    }

    /// Returns the ordered swatches to show in the inline horizontal menu strip:
    /// 1. Pinned swatches first (respecting `manualOrder`, then frecency).
    /// 2. Unpinned swatches next (respecting explicit `manualOrder` if dragged, otherwise smart frecency descending, then default order).
    public func orderedStripSwatches(for kind: SmartColorPaletteKind, now: Date = Date()) -> [SmartColorSwatch] {
        let all = swatches(for: kind)
        let indexed = Array(all.enumerated())

        let sorted = indexed.sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element

            // 1. Pinned always precedes unpinned
            if a.isPinned != b.isPinned {
                return a.isPinned
            }

            // 2. If both have explicit manualOrder (from drag-reorder), honor it
            if let oa = a.manualOrder, let ob = b.manualOrder, oa != ob {
                return oa < ob
            }
            if a.manualOrder != nil && b.manualOrder == nil {
                return true
            }
            if a.manualOrder == nil && b.manualOrder != nil {
                return false
            }

            // 3. Smart Frecency score (higher = more frequently & recently used)
            let sa = a.frecencyScore(now: now)
            let sb = b.frecencyScore(now: now)
            if abs(sa - sb) > 0.0001 {
                return sa > sb
            }

            // 4. Stable fallback to original order
            return lhs.offset < rhs.offset
        }.map(\.element)

        return Array(sorted.prefix(maxVisibleStripCount))
    }

    // MARK: - Mutations

    /// Records usage of a color (preset or brand-new custom color from the universal rainbow wheel).
    public func recordUsage(hex rawHex: String, name: String? = nil, for kind: SmartColorPaletteKind, now: Date = Date()) {
        let hex = Self.normalizeHex(rawHex)
        guard !hex.isEmpty else { return }

        var list = swatches(for: kind)
        if let idx = list.firstIndex(where: { $0.hex == hex }) {
            list[idx].useCount += 1
            list[idx].lastUsedAt = now
            // If an unpinned color wasn't manually ordered, frecency will naturally promote it.
        } else {
            let resolvedName = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? name!
                : hex
            let swatch = SmartColorSwatch(
                hex: hex,
                name: resolvedName,
                isPinned: false,
                manualOrder: nil,
                useCount: 1,
                lastUsedAt: now,
                isCustom: true
            )
            list.insert(swatch, at: 0)
            // Keep total stored custom palette bounded (e.g. max 24 swatches)
            if list.count > 24 {
                if let evictIdx = list.lastIndex(where: { !$0.isPinned }) {
                    list.remove(at: evictIdx)
                }
            }
        }
        setSwatches(list, for: kind)
    }

    /// Toggles pin status on a swatch. Pinned swatches stay anchored at the front of the strip.
    @discardableResult
    public func togglePin(hex rawHex: String, for kind: SmartColorPaletteKind) -> Bool {
        let hex = Self.normalizeHex(rawHex)
        var list = swatches(for: kind)
        guard let idx = list.firstIndex(where: { $0.hex == hex }) else { return false }
        list[idx].isPinned.toggle()
        if list[idx].isPinned {
            // Place newly pinned item at the end of existing pinned items
            let maxPinnedOrder = list.filter { $0.isPinned && $0.hex != hex }.compactMap(\.manualOrder).max() ?? -1
            list[idx].manualOrder = maxPinnedOrder + 1
        } else {
            // Clear manual order when unpinned so frecency takes over smoothly
            list[idx].manualOrder = nil
        }
        setSwatches(list, for: kind)
        return list[idx].isPinned
    }

    /// Reorders swatches in the visible strip from `sourceHex` to `targetIndex` (persisting explicit `manualOrder`).
    public func reorder(sourceHex rawHex: String, toVisibleIndex targetIndex: Int, for kind: SmartColorPaletteKind, now: Date = Date()) {
        let hex = Self.normalizeHex(rawHex)
        var visible = orderedStripSwatches(for: kind, now: now)
        guard let fromIndex = visible.firstIndex(where: { $0.hex == hex }) else { return }
        let clampedTarget = min(max(0, targetIndex), max(0, visible.count - 1))
        guard fromIndex != clampedTarget else { return }

        let moved = visible.remove(at: fromIndex)
        visible.insert(moved, at: clampedTarget)

        var all = swatches(for: kind)
        // Assign contiguous manualOrder to all visible items in their exact new order
        for (orderIdx, item) in visible.enumerated() {
            if let idx = all.firstIndex(where: { $0.hex == item.hex }) {
                all[idx].manualOrder = orderIdx
            }
        }
        setSwatches(all, for: kind)
    }

    public func resetToDefaults(for kind: SmartColorPaletteKind) {
        switch kind {
        case .textColor:
            setSwatches(Self.defaultTextSwatches, for: .textColor)
        case .highlight:
            setSwatches(Self.defaultHighlightSwatches, for: .highlight)
        }
    }

    // MARK: - Persistence & Normalization

    public nonisolated static func normalizeHex(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.hasPrefix("#") {
            return trimmed
        }
        return "#\(trimmed)"
    }

    private func setSwatches(_ list: [SmartColorSwatch], for kind: SmartColorPaletteKind) {
        switch kind {
        case .textColor:
            textSwatches = list
            persist(list, key: textStorageKey)
        case .highlight:
            highlightSwatches = list
            persist(list, key: highlightStorageKey)
        }
    }

    private func load() {
        textSwatches = decode(key: textStorageKey) ?? Self.defaultTextSwatches
        highlightSwatches = decode(key: highlightStorageKey) ?? Self.defaultHighlightSwatches
    }

    private func persist(_ list: [SmartColorSwatch], key: String) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(list) {
            userDefaults.set(data, forKey: key)
        }
    }

    private func decode(key: String) -> [SmartColorSwatch]? {
        guard let data = userDefaults.data(forKey: key) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode([SmartColorSwatch].self, from: data)
    }
}
