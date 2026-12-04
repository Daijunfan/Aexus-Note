import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Internal Light Paper / Dark Mode Surface Helpers

@MainActor
internal enum NotionSurfaceStyle {
    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.canvasBackground(scheme)
    }

    static func cardBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.cardBackground(scheme)
    }

    static func panelBackground(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.panelBackground(scheme)
    }

    static func subtleFill(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.subtleFill(scheme)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.hoverFill(scheme)
    }

    static func border(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.border(scheme)
    }

    static func strongBorder(_ scheme: ColorScheme) -> Color {
        WorkspaceDesignTokens.strongBorder(scheme)
    }

    static let overdueColor: Color = WorkspaceDesignTokens.overdueColor

    static func adaptiveColor(forHex hex: String, scheme: ColorScheme) -> Color {
        let normalized = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .uppercased()
        if normalized == "007AFF" {
            return WorkspaceDesignTokens.adaptiveAccentBlue(scheme)
        }
        return Color(wsHex: hex)
    }

    static let swatchHexes: [String] = [
        "#007AFF", "#5856D6", "#AF52DE", "#FF2D55", "#FF3B30",
        "#FF9500", "#E5A900", "#34C759", "#00C7BE", "#8E8E93"
    ]

    static let databaseIcons: [String] = [
        "checklist", "rectangle.split.3x1", "tablecells", "calendar",
        "square.grid.2x2", "tray.full", "folder.fill", "star.fill",
        "bolt.fill", "hammer.fill", "book.fill", "flag.fill"
    ]

    static func contrastingForeground(forHex hex: String) -> Color {
        let trimmed = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard trimmed.count == 6, let value = UInt64(trimmed, radix: 16) else {
            return .white
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.56 ? Color.black.opacity(0.88) : Color.white
    }

    static func shortDateText(_ date: Date, includeTime: Bool = false) -> String {
        let isEn = L10n.isEnglish
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let today = L10n.t("今天", "Today")
            if includeTime {
                let timeStr = (isEn ? enTimeFormatter : zhTimeFormatter).string(from: date)
                return isEn ? "\(today), \(timeStr)" : "\(today) \(timeStr)"
            }
            return today
        }
        if calendar.isDateInTomorrow(date) {
            let tomorrow = L10n.t("明天", "Tomorrow")
            if includeTime {
                let timeStr = (isEn ? enTimeFormatter : zhTimeFormatter).string(from: date)
                return isEn ? "\(tomorrow), \(timeStr)" : "\(tomorrow) \(timeStr)"
            }
            return tomorrow
        }
        if calendar.isDateInYesterday(date) {
            let yesterday = L10n.t("昨天", "Yesterday")
            if includeTime {
                let timeStr = (isEn ? enTimeFormatter : zhTimeFormatter).string(from: date)
                return isEn ? "\(yesterday), \(timeStr)" : "\(yesterday) \(timeStr)"
            }
            return yesterday
        }
        if includeTime {
            return (isEn ? enDateTimeFormatter : zhDateTimeFormatter).string(from: date)
        }
        return (isEn ? enDateFormatter : zhDateFormatter).string(from: date)
    }

    static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value && abs(value) < Double(Int.max) {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
    }

    static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }

    static func monthYearText(_ date: Date) -> String {
        (L10n.isEnglish ? enMonthYearFormatter : zhMonthYearFormatter).string(from: date)
    }

    private static let enMonthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateFormat = "MMMM yyyy"
        return df
    }()

    private static let zhMonthYearFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "yyyy年M月"
        return df
    }()

    private static let enDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    private static let zhDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

    private static let enTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .none
        df.timeStyle = .short
        return df
    }()

    private static let zhTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let enDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US")
        df.dateStyle = .short
        df.timeStyle = .short
        return df
    }()

    private static let zhDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hans")
        df.dateFormat = "yyyy/M/d HH:mm"
        return df
    }()
}
