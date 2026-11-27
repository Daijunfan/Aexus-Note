import Foundation
import SwiftUI

// MARK: - Active Surface & Deterministic Back/Forward History

/// Top-level center canvas surface inside the Notion Block Workspace Studio.
public enum BlockWorkspaceActiveSurface: Hashable, Codable, Sendable, Identifiable {
    case home
    case page(UUID)
    case database(UUID)

    public var id: String {
        switch self {
        case .home:
            return "home"
        case .page(let pageId):
            return "page:\(pageId.uuidString)"
        case .database(let dbId):
            return "database:\(dbId.uuidString)"
        }
    }

    public var pageId: UUID? {
        if case .page(let id) = self { return id }
        return nil
    }

    public var databaseId: UUID? {
        if case .database(let id) = self { return id }
        return nil
    }
}

/// Deterministic navigation history stack across Home, Block Pages, and Structured Databases.
public struct BlockWorkspaceNavigationHistory: Equatable, Sendable {
    public private(set) var entries: [BlockWorkspaceActiveSurface]
    public private(set) var currentIndex: Int
    public let maxEntries: Int

    public init(initial: BlockWorkspaceActiveSurface = .home, maxEntries: Int = 64) {
        self.entries = [initial]
        self.currentIndex = 0
        self.maxEntries = max(4, maxEntries)
    }

    public var current: BlockWorkspaceActiveSurface {
        guard currentIndex >= 0 && currentIndex < entries.count else { return .home }
        return entries[currentIndex]
    }

    public var canGoBack: Bool {
        currentIndex > 0
    }

    public var canGoForward: Bool {
        currentIndex >= 0 && currentIndex < entries.count - 1
    }

    public mutating func visit(_ surface: BlockWorkspaceActiveSurface) {
        if current == surface { return }
        if currentIndex >= 0 && currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }
        entries.append(surface)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        currentIndex = entries.count - 1
    }

    @discardableResult
    public mutating func goBack() -> BlockWorkspaceActiveSurface? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return entries[currentIndex]
    }

    @discardableResult
    public mutating func goForward() -> BlockWorkspaceActiveSurface? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return entries[currentIndex]
    }

    public mutating func prune(validPageIds: Set<UUID>, validDatabaseIds: Set<UUID>) {
        var filtered: [BlockWorkspaceActiveSurface] = []
        var nextIndex = 0
        for (idx, item) in entries.enumerated() {
            let keep: Bool
            switch item {
            case .home:
                keep = true
            case .page(let id):
                keep = validPageIds.contains(id)
            case .database(let id):
                keep = validDatabaseIds.contains(id)
            }
            guard keep else { continue }
            if filtered.last == item {
                if idx <= currentIndex {
                    nextIndex = max(0, filtered.count - 1)
                }
                continue
            }
            filtered.append(item)
            if idx <= currentIndex {
                nextIndex = filtered.count - 1
            }
        }
        if filtered.isEmpty {
            filtered = [.home]
            nextIndex = 0
        }
        entries = filtered
        currentIndex = min(max(0, nextIndex), entries.count - 1)
    }
}

// MARK: - Template Categories & Time-Aware Command Deck Formatting

public enum BlockWorkspaceTemplateCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all = "all"
    case essentials = "essentials"
    case engineering = "engineering"
    case research = "research"
    case reflection = "reflection"
    case databases = "databases"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .essentials: return "每日效率"
        case .engineering: return "研发与项目"
        case .research: return "学术精读"
        case .reflection: return "复盘手记"
        case .databases: return "多视图数据库"
        }
    }

    public var systemImage: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .essentials: return "sun.max"
        case .engineering: return "hammer"
        case .research: return "sparkles.rectangle.stack"
        case .reflection: return "leaf"
        case .databases: return "tablecells"
        }
    }
}

/// Pure formatting helpers for the Home Command Deck, Daily Brief naming, and relative timestamps.
public enum BlockWorkspaceTimeFormatter {
    private static let dateKeyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    public static func todayDateKey(now: Date = Date()) -> String {
        dateKeyFormatter.string(from: now)
    }

    public static func dailyBriefTitle(now: Date = Date()) -> String {
        "\(todayDateKey(now: now)) · 今日情报与行动手记"
    }

    public static func greeting(now: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        if hour < 6 { return "深夜专注" }
        if hour < 12 { return "早安" }
        if hour < 18 { return "下午好" }
        return "晚上好"
    }

    public static func subtitle(now: Date = Date(), calendar: Calendar = .current) -> String {
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        let day = calendar.component(.day, from: now)
        let weekdayIdx = calendar.component(.weekday, from: now) // 1 = Sun ... 7 = Sat
        let weekdays = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
        let weekday = weekdays[max(0, min(6, weekdayIdx - 1))]
        let weekOfYear = calendar.component(.weekOfYear, from: now)
        return "\(year)年\(month)月\(day)日 · \(weekday) · 第 \(weekOfYear) 周"
    }

    public static func relativeUpdatedString(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 {
            return "刚刚"
        }
        if seconds < 3600 {
            return "\(Int(seconds / 60)) 分钟前"
        }
        if calendar.isDateInToday(date) {
            return "今天 \(timeFormatter.string(from: date))"
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 \(timeFormatter.string(from: date))"
        }
        return shortDateFormatter.string(from: date)
    }
}
