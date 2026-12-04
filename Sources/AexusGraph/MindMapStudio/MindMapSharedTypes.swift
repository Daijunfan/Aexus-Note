import Foundation
import CoreGraphics
import AexusCore

// MARK: - Shared Value Types & Codecs for MindMapStudio

/// Automatic hierarchical topic numbering format.
public enum XmindNumberingStyle: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case none
    case decimal
    case roman
    case legal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return L10n.t("关闭", "Off")
        case .decimal: return "1.1.2"
        case .roman: return "I.A.1"
        case .legal: return "1.a.i"
        }
    }
}

/// Global branch line stroke weight preset.
public enum XmindBranchWeight: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case thin
    case regular
    case bold

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .thin: return L10n.t("纤细", "Fine")
        case .regular: return L10n.t("适中", "Medium")
        case .bold: return L10n.t("粗壮", "Bold")
        }
    }

    public var scaleFactor: CGFloat {
        switch self {
        case .thin: return 0.76
        case .regular: return 1.0
        case .bold: return 1.38
        }
    }
}

/// Category grouping for topic markers.
public enum XmindMarkerCategory: String, CaseIterable, Hashable, Sendable, Identifiable {
    case priority
    case progress
    case symbol

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority: return L10n.t("优先级", "Priority")
        case .progress: return L10n.t("任务进度", "Task Progress")
        case .symbol: return L10n.t("符号标记", "Symbols")
        }
    }
}

/// Topic markers (Priority 1–5, Task Progress 0%–100%, and Symbols).
public enum XmindTopicMarker: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case priority1
    case priority2
    case priority3
    case priority4
    case priority5
    case task0
    case task25
    case task50
    case task75
    case task100
    case star
    case flag
    case idea
    case fire
    case heart
    case question
    case warning
    case check

    public var id: String { rawValue }

    public var category: XmindMarkerCategory {
        switch self {
        case .priority1, .priority2, .priority3, .priority4, .priority5:
            return .priority
        case .task0, .task25, .task50, .task75, .task100:
            return .progress
        case .star, .flag, .idea, .fire, .heart, .question, .warning, .check:
            return .symbol
        }
    }

    public static func markers(in category: XmindMarkerCategory) -> [XmindTopicMarker] {
        allCases.filter { $0.category == category }
    }

    public var displayName: String {
        switch self {
        case .priority1: return L10n.t("优先级 1", "Priority 1")
        case .priority2: return L10n.t("优先级 2", "Priority 2")
        case .priority3: return L10n.t("优先级 3", "Priority 3")
        case .priority4: return L10n.t("优先级 4", "Priority 4")
        case .priority5: return L10n.t("优先级 5", "Priority 5")
        case .task0: return L10n.t("未开始 (0%)", "Not Started (0%)")
        case .task25: return L10n.t("已完成 25%", "25% Complete")
        case .task50: return L10n.t("已完成 50%", "50% Complete")
        case .task75: return L10n.t("已完成 75%", "75% Complete")
        case .task100: return L10n.t("已完成 (100%)", "Completed (100%)")
        case .star: return L10n.t("星标", "Star")
        case .flag: return L10n.t("旗帜", "Flag")
        case .idea: return L10n.t("灵感", "Idea")
        case .fire: return L10n.t("紧急", "Urgent")
        case .heart: return L10n.t("收藏", "Favorite")
        case .question: return L10n.t("疑问", "Question")
        case .warning: return L10n.t("警告", "Warning")
        case .check: return L10n.t("完成", "Done")
        }
    }

    public var shortBadgeText: String {
        switch self {
        case .priority1: return "P1"
        case .priority2: return "P2"
        case .priority3: return "P3"
        case .priority4: return "P4"
        case .priority5: return "P5"
        case .task0: return "0%"
        case .task25: return "25%"
        case .task50: return "50%"
        case .task75: return "75%"
        case .task100: return "100%"
        case .star: return "★"
        case .flag: return "⚑"
        case .idea: return "!"
        case .fire: return "🔥"
        case .heart: return "♥"
        case .question: return "?"
        case .warning: return "⚠"
        case .check: return "✓"
        }
    }

    public var systemImage: String {
        switch self {
        case .priority1: return "1.circle.fill"
        case .priority2: return "2.circle.fill"
        case .priority3: return "3.circle.fill"
        case .priority4: return "4.circle.fill"
        case .priority5: return "5.circle.fill"
        case .task0: return "circle.dotted"
        case .task25: return "chart.pie"
        case .task50: return "circle.lefthalf.filled"
        case .task75: return "circle.inset.filled"
        case .task100: return "checkmark.circle.fill"
        case .star: return "star.fill"
        case .flag: return "flag.fill"
        case .idea: return "lightbulb.fill"
        case .fire: return "flame.fill"
        case .heart: return "heart.fill"
        case .question: return "questionmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .check: return "checkmark.seal.fill"
        }
    }

    public var colorHex: String {
        switch self {
        case .priority1: return "#EF4444"
        case .priority2: return "#F97316"
        case .priority3: return "#3B82F6"
        case .priority4: return "#10B981"
        case .priority5: return "#64748B"
        case .task0: return "#94A3B8"
        case .task25: return "#F59E0B"
        case .task50: return "#3B82F6"
        case .task75: return "#8B5CF6"
        case .task100: return "#10B981"
        case .star: return "#F59E0B"
        case .flag: return "#EF4444"
        case .idea: return "#EAB308"
        case .fire: return "#F97316"
        case .heart: return "#EC4899"
        case .question: return "#6366F1"
        case .warning: return "#F59E0B"
        case .check: return "#10B981"
        }
    }
}

/// 24 Curated Vector Stickers (Zero External Image Assets).
public enum XmindSticker: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case rocket, target, trophy, brain, chart, calendar
    case palette, shield, sparkles, lightbulb, crown, compass
    case gear, bug, code, book, team, money
    case clock, checkSeal, lock, globe, megaphone, flag

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rocket: return L10n.t("启动", "Launch")
        case .target: return L10n.t("目标", "Goal")
        case .trophy: return L10n.t("成就", "Win")
        case .brain: return L10n.t("思考 / AI", "AI / Think")
        case .chart: return L10n.t("增长", "Growth")
        case .calendar: return L10n.t("日程", "Schedule")
        case .palette: return L10n.t("设计", "Design")
        case .shield: return L10n.t("安全", "Security")
        case .sparkles: return L10n.t("亮点", "Magic")
        case .lightbulb: return L10n.t("灵感", "Idea")
        case .crown: return L10n.t("核心", "Core")
        case .compass: return L10n.t("战略", "Strategy")
        case .gear: return L10n.t("引擎", "Engine")
        case .bug: return L10n.t("缺陷", "Bug")
        case .code: return L10n.t("代码", "Code")
        case .book: return L10n.t("知识", "Knowledge")
        case .team: return L10n.t("团队", "Team")
        case .money: return L10n.t("营收", "Revenue")
        case .clock: return L10n.t("截止", "Deadline")
        case .checkSeal: return L10n.t("已通过", "Approved")
        case .lock: return L10n.t("私密", "Private")
        case .globe: return L10n.t("全球", "Global")
        case .megaphone: return L10n.t("推广", "Marketing")
        case .flag: return L10n.t("里程碑", "Milestone")
        }
    }

    public var systemImage: String {
        switch self {
        case .rocket: return "flame.fill"
        case .target: return "scope"
        case .trophy: return "trophy.fill"
        case .brain: return "brain.head.profile"
        case .chart: return "chart.line.uptrend.xyaxis"
        case .calendar: return "calendar.badge.clock"
        case .palette: return "paintpalette.fill"
        case .shield: return "checkmark.shield.fill"
        case .sparkles: return "sparkles"
        case .lightbulb: return "lightbulb.max.fill"
        case .crown: return "crown.fill"
        case .compass: return "safari.fill"
        case .gear: return "gearshape.2.fill"
        case .bug: return "ant.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .book: return "book.closed.fill"
        case .team: return "person.3.fill"
        case .money: return "dollarsign.circle.fill"
        case .clock: return "alarm.fill"
        case .checkSeal: return "checkmark.seal.fill"
        case .lock: return "lock.shield.fill"
        case .globe: return "globe.asia.australia.fill"
        case .megaphone: return "megaphone.fill"
        case .flag: return "flag.checkered"
        }
    }

    public var badgeGlyph: String {
        switch self {
        case .rocket: return "🚀"
        case .target: return "🎯"
        case .trophy: return "🏆"
        case .brain: return "🧠"
        case .chart: return "📈"
        case .calendar: return "📅"
        case .palette: return "🎨"
        case .shield: return "🛡️"
        case .sparkles: return "✨"
        case .lightbulb: return "💡"
        case .crown: return "👑"
        case .compass: return "🧭"
        case .gear: return "⚙️"
        case .bug: return "🐞"
        case .code: return "💻"
        case .book: return "📚"
        case .team: return "👥"
        case .money: return "💰"
        case .clock: return "⏰"
        case .checkSeal: return "✅"
        case .lock: return "🔒"
        case .globe: return "🌍"
        case .megaphone: return "📣"
        case .flag: return "🏁"
        }
    }

    public var primaryHex: String {
        switch self {
        case .rocket: return "#F97316"
        case .target: return "#EF4444"
        case .trophy: return "#EAB308"
        case .brain: return "#8B5CF6"
        case .chart: return "#10B981"
        case .calendar: return "#3B82F6"
        case .palette: return "#EC4899"
        case .shield: return "#0EA5E9"
        case .sparkles: return "#A855F7"
        case .lightbulb: return "#F59E0B"
        case .crown: return "#D97706"
        case .compass: return "#06B6D4"
        case .gear: return "#64748B"
        case .bug: return "#DC2626"
        case .code: return "#2563EB"
        case .book: return "#0D9488"
        case .team: return "#6366F1"
        case .money: return "#16A34A"
        case .clock: return "#F43F5E"
        case .checkSeal: return "#059669"
        case .lock: return "#475569"
        case .globe: return "#0284C7"
        case .megaphone: return "#EA580C"
        case .flag: return "#7C3AED"
        }
    }

    public var secondaryHex: String {
        switch self {
        case .rocket: return "#EF4444"
        case .target: return "#F97316"
        case .trophy: return "#F59E0B"
        case .brain: return "#EC4899"
        case .chart: return "#06B6D4"
        case .calendar: return "#6366F1"
        case .palette: return "#F43F5E"
        case .shield: return "#2563EB"
        case .sparkles: return "#6366F1"
        case .lightbulb: return "#F97316"
        case .crown: return "#F59E0B"
        case .compass: return "#3B82F6"
        case .gear: return "#334155"
        case .bug: return "#991B1B"
        case .code: return "#4F46E5"
        case .book: return "#10B981"
        case .team: return "#8B5CF6"
        case .money: return "#10B981"
        case .clock: return "#FB7185"
        case .checkSeal: return "#10B981"
        case .lock: return "#1E293B"
        case .globe: return "#0EA5E9"
        case .megaphone: return "#F59E0B"
        case .flag: return "#A855F7"
        }
    }
}

/// Curated MindMap color themes.
public enum XmindColorTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case dawnPaper
    case oceanBreeze
    case botanicalSage
    case sunsetCoral
    case minimalMono
    case paperSketch
    case midnightAurora
    case obsidianStudio
    case executiveSlate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return L10n.t("炫彩彩虹", "Xmind Rainbow")
        case .dawnPaper: return L10n.t("晨曦纸感", "Dawn Paper")
        case .oceanBreeze: return L10n.t("海风澄蓝", "Ocean Breeze")
        case .botanicalSage: return L10n.t("森系鼠尾草", "Botanical Sage")
        case .sunsetCoral: return L10n.t("落日珊瑚", "Sunset Coral")
        case .minimalMono: return L10n.t("极简墨黑", "Minimal Ink")
        case .paperSketch: return L10n.t("画室手绘", "Atelier Sketch")
        case .midnightAurora: return L10n.t("午夜极光", "Midnight Aurora")
        case .obsidianStudio: return L10n.t("曜石鎏金", "Obsidian Gold")
        case .executiveSlate: return L10n.t("商务深蓝", "Executive Navy")
        }
    }

    public var isDark: Bool {
        switch self {
        case .midnightAurora, .obsidianStudio, .executiveSlate: return true
        default: return false
        }
    }

    public var canvasBackgroundHex: String {
        switch self {
        case .rainbow: return "#F8FAFC"
        case .dawnPaper: return "#FAF7F2"
        case .oceanBreeze: return "#F3F8FC"
        case .botanicalSage: return "#F4F8F5"
        case .sunsetCoral: return "#FDF7F5"
        case .minimalMono: return "#FAFAFA"
        case .paperSketch: return "#FBF8F1"
        case .midnightAurora: return "#0D1321"
        case .obsidianStudio: return "#14161A"
        case .executiveSlate: return "#0B1622"
        }
    }

    public var toolbarBackgroundHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FCF9F5"
        case .oceanBreeze: return "#F8FBFE"
        case .botanicalSage: return "#F8FBF9"
        case .sunsetCoral: return "#FFFBF9"
        case .minimalMono: return "#FFFFFF"
        case .paperSketch: return "#FDFBF7"
        case .midnightAurora: return "#121A2C"
        case .obsidianStudio: return "#1B1E24"
        case .executiveSlate: return "#101E2E"
        }
    }

    public var cardFillHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FFFDF9"
        case .oceanBreeze: return "#FFFFFF"
        case .botanicalSage: return "#FFFFFF"
        case .sunsetCoral: return "#FFFFFF"
        case .minimalMono: return "#FFFFFF"
        case .paperSketch: return "#FFFDF7"
        case .midnightAurora: return "#162036"
        case .obsidianStudio: return "#1E222B"
        case .executiveSlate: return "#15263B"
        }
    }

    public var centralTopicHex: String {
        switch self {
        case .rainbow: return "#1E293B"
        case .dawnPaper: return "#2C241E"
        case .oceanBreeze: return "#0F4C81"
        case .botanicalSage: return "#1B4332"
        case .sunsetCoral: return "#9D174D"
        case .minimalMono: return "#18181B"
        case .paperSketch: return "#2D3142"
        case .midnightAurora: return "#4F46E5"
        case .obsidianStudio: return "#D97706"
        case .executiveSlate: return "#0EA5E9"
        }
    }

    public var centralTopicSecondaryHex: String {
        switch self {
        case .rainbow: return "#334155"
        case .dawnPaper: return "#4A3B31"
        case .oceanBreeze: return "#1D6FA5"
        case .botanicalSage: return "#2D6A4F"
        case .sunsetCoral: return "#BE185D"
        case .minimalMono: return "#27272A"
        case .paperSketch: return "#4F5D75"
        case .midnightAurora: return "#7C3AED"
        case .obsidianStudio: return "#F59E0B"
        case .executiveSlate: return "#2563EB"
        }
    }

    public var branchPaletteHexes: [String] {
        switch self {
        case .rainbow:
            return ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EC4899", "#06B6D4"]
        case .dawnPaper:
            return ["#C85A32", "#D49B27", "#3D7A5A", "#4A6FA5", "#8B5A8C", "#2A8C82"]
        case .oceanBreeze:
            return ["#0284C7", "#0EA5E9", "#0D9488", "#2563EB", "#6366F1", "#06B6D4"]
        case .botanicalSage:
            return ["#2D6A4F", "#40916C", "#74A57F", "#D4A017", "#3A86A8", "#52B788"]
        case .sunsetCoral:
            return ["#E11D48", "#F97316", "#EC4899", "#D97706", "#9333EA", "#F43F5E"]
        case .minimalMono:
            return ["#27272A", "#3F3F46", "#52525B", "#18181B", "#4B5563", "#334155"]
        case .paperSketch:
            return ["#E07A5F", "#3D405B", "#81B29A", "#E9C46A", "#457B9D", "#9B5DE5"]
        case .midnightAurora:
            return ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"]
        case .obsidianStudio:
            return ["#F59E0B", "#60A5FA", "#34D399", "#C084FC", "#F472B6", "#2DD4BF"]
        case .executiveSlate:
            return ["#38BDF8", "#2DD4BF", "#818CF8", "#F59E0B", "#FB7185", "#34D399"]
        }
    }

    public func branchColorHex(at index: Int) -> String {
        let palette = branchPaletteHexes
        guard !palette.isEmpty else { return GraphTheme.accentYellowHex }
        let safeIdx = ((index % palette.count) + palette.count) % palette.count
        return palette[safeIdx]
    }
}

/// Timeline zoom resolution for Gantt View.
public enum XmindGanttScale: String, CaseIterable, Hashable, Sendable, Identifiable {
    case day
    case week
    case month

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .day: return L10n.t("日", "Day")
        case .week: return L10n.t("周", "Week")
        case .month: return L10n.t("月", "Month")
        }
    }

    public var pointsPerDay: CGFloat {
        switch self {
        case .day: return 34.0
        case .week: return 16.0
        case .month: return 7.5
        }
    }
}

/// Filter options in Gantt View.
public enum XmindGanttFilter: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all
    case scheduled
    case inProgress
    case overdue

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return L10n.t("全部主题", "All Topics")
        case .scheduled: return L10n.t("已排期", "Scheduled")
        case .inProgress: return L10n.t("进行中", "In Progress")
        case .overdue: return L10n.t("已逾期", "Overdue")
        }
    }
}

/// Presentation themes for Pitch Mode.
public enum XmindPitchTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case midnightCinema
    case editorialPaper
    case auroraGradient
    case emeraldExecutive
    case minimalSwiss

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .midnightCinema: return L10n.t("午夜影院", "Midnight")
        case .editorialPaper: return L10n.t("刊物纸感", "Editorial")
        case .auroraGradient: return L10n.t("极光渐变", "Aurora")
        case .emeraldExecutive: return L10n.t("翡翠商务", "Executive")
        case .minimalSwiss: return L10n.t("瑞士极简", "Swiss")
        }
    }

    public var isDark: Bool {
        switch self {
        case .editorialPaper, .minimalSwiss: return false
        default: return true
        }
    }

    public var bgStartHex: String {
        switch self {
        case .midnightCinema: return "#0B1120"
        case .editorialPaper: return "#FAF6EE"
        case .auroraGradient: return "#140F2D"
        case .emeraldExecutive: return "#091D1A"
        case .minimalSwiss: return "#FFFFFF"
        }
    }

    public var bgEndHex: String {
        switch self {
        case .midnightCinema: return "#172554"
        case .editorialPaper: return "#F1E9DC"
        case .auroraGradient: return "#2E1065"
        case .emeraldExecutive: return "#113832"
        case .minimalSwiss: return "#F3F4F6"
        }
    }
}

// MARK: - Topic Numbering Formatter

public enum XmindNumberingEngine {
    public static func format(path: [Int], style: XmindNumberingStyle) -> String {
        guard !path.isEmpty else { return "" }
        switch style {
        case .none:
            return ""
        case .decimal:
            return path.map(String.init).joined(separator: ".") + (path.count == 1 ? "." : "")
        case .roman:
            let depth = path.count
            let last = path[depth - 1]
            switch depth {
            case 1: return "\(toRoman(last))."
            case 2: return "\(toAlpha(last, uppercase: true))."
            case 3: return "\(last)."
            default: return "\(toAlpha(last, uppercase: false)))"
            }
        case .legal:
            let depth = path.count
            let last = path[depth - 1]
            switch depth {
            case 1: return "\(last)."
            case 2: return "\(toAlpha(last, uppercase: false))."
            case 3: return "\(toRoman(last).lowercased())."
            default: return "(\(last))"
            }
        }
    }

    private static func toRoman(_ n: Int) -> String {
        let numerals: [(Int, String)] = [
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]
        var remaining = max(1, min(399, n))
        var out = ""
        for (value, symbol) in numerals {
            while remaining >= value {
                out += symbol
                remaining -= value
            }
        }
        return out
    }

    private static func toAlpha(_ n: Int, uppercase: Bool) -> String {
        let idx = max(0, (n - 1) % 26)
        let base: UInt32 = uppercase ? 65 : 97
        if let scalar = UnicodeScalar(base + UInt32(idx)) {
            return String(scalar)
        }
        return "\(n)"
    }
}

// MARK: - Topic LaTeX Math Formatter

public enum XmindLaTeXFormatter {
    private static let symbolMap: [(String, String)] = [
        ("\\Rightarrow", "⇒"), ("\\Leftarrow", "⇐"), ("\\Leftrightarrow", "⇔"),
        ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\to", "→"),
        ("\\infty", "∞"), ("\\approx", "≈"), ("\\neq", "≠"), ("\\ne", "≠"),
        ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
        ("\\pm", "±"), ("\\mp", "∓"), ("\\times", "×"), ("\\div", "÷"), ("\\cdot", "·"),
        ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\partial", "∂"), ("\\nabla", "∇"),
        ("\\forall", "∀"), ("\\exists", "∃"), ("\\in", "∈"), ("\\notin", "∉"), ("\\subset", "⊂"),
        ("\\cup", "∪"), ("\\cap", "∩"), ("\\emptyset", "∅"), ("\\angle", "∠"), ("\\degree", "°"),
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
        ("\\epsilon", "ε"), ("\\zeta", "ζ"), ("\\eta", "η"), ("\\theta", "θ"),
        ("\\lambda", "λ"), ("\\mu", "μ"), ("\\nu", "ν"), ("\\xi", "ξ"),
        ("\\pi", "π"), ("\\rho", "ρ"), ("\\sigma", "σ"), ("\\tau", "τ"),
        ("\\phi", "φ"), ("\\chi", "χ"), ("\\psi", "ψ"), ("\\omega", "ω"),
        ("\\Gamma", "Γ"), ("\\Delta", "Δ"), ("\\Theta", "Θ"), ("\\Lambda", "Λ"),
        ("\\Pi", "Π"), ("\\Sigma", "Σ"), ("\\Phi", "Φ"), ("\\Psi", "Ψ"), ("\\Omega", "Ω")
    ]

    private static let superMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "x": "ˣ", "y": "ʸ", "k": "ᵏ", "t": "ᵗ", "T": "ᵀ",
        "α": "ᵅ", "β": "ᵝ", "γ": "ᵞ"
    ]

    private static let subMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
    ]

    public static func prettyMath(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("$$") && s.hasSuffix("$$") && s.count >= 4 {
            s = String(s.dropFirst(2).dropLast(2))
        } else if s.hasPrefix("$") && s.hasSuffix("$") && s.count >= 2 {
            s = String(s.dropFirst(1).dropLast(1))
        }
        for delimiterCmd in ["\\left", "\\right", "\\bigl", "\\bigr", "\\Bigl", "\\Bigr", "\\big", "\\Big"] {
            s = replaceControlWord(delimiterCmd, with: "", in: s)
        }
        for wrapper in ["\\text", "\\mathrm", "\\mathbf", "\\mathit", "\\operatorname"] {
            s = replaceUnaryMacro(wrapper, in: s) { $0 }
        }
        s = replaceBinaryMacro("\\frac", in: s) { num, den in
            let simpleNum = !num.contains(where: { "+- (".contains($0) })
            let simpleDen = !den.contains(where: { "+- (".contains($0) })
            let nStr = simpleNum ? num : "(\(num))"
            let dStr = simpleDen ? den : "(\(den))"
            return "\(nStr)/\(dStr)"
        }
        s = replaceUnaryMacro("\\sqrt", in: s) { inner in "√(\(inner))" }
        for (latex, glyph) in symbolMap {
            s = replaceControlWord(latex, with: glyph, in: s)
        }
        s = convertScripts(in: s, trigger: "^", map: superMap)
        s = convertScripts(in: s, trigger: "_", map: subMap)
        s = s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceControlWord(_ cmd: String, with replacement: String, in input: String) -> String {
        var out = ""
        var searchStart = input.startIndex
        while let range = input.range(of: cmd, range: searchStart..<input.endIndex) {
            let after = range.upperBound
            let isBoundary: Bool
            if after < input.endIndex {
                let ch = input[after]
                isBoundary = !(ch.isASCII && ch.isLetter)
            } else {
                isBoundary = true
            }
            if isBoundary {
                out.append(contentsOf: input[searchStart..<range.lowerBound])
                out.append(contentsOf: replacement)
                searchStart = after
            } else {
                out.append(contentsOf: input[searchStart..<after])
                searchStart = after
            }
        }
        out.append(contentsOf: input[searchStart..<input.endIndex])
        return out
    }

    private static func replaceUnaryMacro(_ macro: String, in input: String, transform: (String) -> String) -> String {
        var text = input
        while let range = text.range(of: macro + "{") {
            let start = range.upperBound
            if let end = matchingBrace(in: text, from: start) {
                let inner = String(text[start..<end])
                text.replaceSubrange(range.lowerBound...end, with: transform(inner))
            } else {
                break
            }
        }
        return text
    }

    private static func replaceBinaryMacro(_ macro: String, in input: String, transform: (String, String) -> String) -> String {
        var text = input
        while let range = text.range(of: macro + "{") {
            let start1 = range.upperBound
            guard let end1 = matchingBrace(in: text, from: start1) else { break }
            let after1 = text.index(after: end1)
            guard after1 < text.endIndex, text[after1] == "{" else { break }
            let start2 = text.index(after: after1)
            guard let end2 = matchingBrace(in: text, from: start2) else { break }
            let first = String(text[start1..<end1])
            let second = String(text[start2..<end2])
            text.replaceSubrange(range.lowerBound...end2, with: transform(first, second))
        }
        return text
    }

    private static func matchingBrace(in text: String, from start: String.Index) -> String.Index? {
        var depth = 1
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 { return idx }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func convertScripts(in input: String, trigger: Character, map: [Character: Character]) -> String {
        var out = ""
        var idx = input.startIndex
        while idx < input.endIndex {
            let ch = input[idx]
            if ch == trigger {
                let next = input.index(after: idx)
                if next < input.endIndex {
                    if input[next] == "{" {
                        let contentStart = input.index(after: next)
                        if let close = matchingBrace(in: input, from: contentStart) {
                            let content = String(input[contentStart..<close])
                            let mapped = content.map { map[$0] ?? $0 }
                            out.append(contentsOf: mapped)
                            idx = input.index(after: close)
                            continue
                        }
                    } else {
                        let single = input[next]
                        out.append(map[single] ?? single)
                        idx = input.index(after: next)
                        continue
                    }
                }
            }
            out.append(ch)
            idx = input.index(after: idx)
        }
        return out
    }
}

// MARK: - XMind Archive Interop Codec Types

public struct XmindImportedTopic: Equatable, Sendable {
    public var sourceId: String
    public var title: String
    public var noteText: String
    public var marker: XmindTopicMarker?
    public var labels: [String]
    public var calloutText: String?
    public var boundaryTitle: String?
    public var summaryTitle: String?
    public var children: [XmindImportedTopic]

    public init(
        sourceId: String = UUID().uuidString,
        title: String,
        noteText: String = "",
        marker: XmindTopicMarker? = nil,
        labels: [String] = [],
        calloutText: String? = nil,
        boundaryTitle: String? = nil,
        summaryTitle: String? = nil,
        children: [XmindImportedTopic] = []
    ) {
        self.sourceId = sourceId
        self.title = title
        self.noteText = noteText
        self.marker = marker
        self.labels = labels
        self.calloutText = calloutText
        self.boundaryTitle = boundaryTitle
        self.summaryTitle = summaryTitle
        self.children = children
    }

    public var totalNodeCount: Int {
        1 + children.reduce(0) { $0 + $1.totalNodeCount }
    }
}

public struct XmindImportedWorkbook: Equatable, Sendable {
    public struct ImportedRelationship: Equatable, Sendable {
        public let sourceTopicId: String
        public let targetTopicId: String
        public let title: String
    }

    public var sheetTitle: String
    public var rootTopic: XmindImportedTopic
    public var relationships: [ImportedRelationship]

    public init(
        sheetTitle: String,
        rootTopic: XmindImportedTopic,
        relationships: [ImportedRelationship] = []
    ) {
        self.sheetTitle = sheetTitle
        self.rootTopic = rootTopic
        self.relationships = relationships
    }
}

public enum XmindWorkbookInterop {
    public static func xmindMarkerId(for marker: XmindTopicMarker) -> String {
        switch marker {
        case .priority1: return "priority-1"
        case .priority2: return "priority-2"
        case .priority3: return "priority-3"
        case .priority4: return "priority-4"
        case .priority5: return "priority-5"
        case .task0: return "task-start"
        case .task25: return "task-quarter"
        case .task50: return "task-half"
        case .task75: return "task-3quar"
        case .task100: return "task-done"
        case .star: return "star-yellow"
        case .flag: return "flag-red"
        case .idea: return "symbol-idea"
        case .fire: return "symbol-attention"
        case .heart: return "symbol-heart"
        case .question: return "symbol-question"
        case .warning: return "symbol-exclam"
        case .check: return "symbol-right"
        }
    }

    public static func marker(fromXmindId raw: String) -> XmindTopicMarker? {
        let lower = raw.lowercased()
        if lower.contains("priority-1") { return .priority1 }
        if lower.contains("priority-2") { return .priority2 }
        if lower.contains("priority-3") { return .priority3 }
        if lower.contains("priority-4") { return .priority4 }
        if lower.contains("priority-5") { return .priority5 }
        if lower.contains("task-start") || lower == "task-0" { return .task0 }
        if lower.contains("task-quarter") || lower.contains("task-oct") { return .task25 }
        if lower.contains("task-half") { return .task50 }
        if lower.contains("task-3quar") || lower.contains("task-7oct") { return .task75 }
        if lower.contains("task-done") { return .task100 }
        if lower.contains("star") { return .star }
        if lower.contains("flag") { return .flag }
        if lower.contains("idea") { return .idea }
        if lower.contains("heart") { return .heart }
        if lower.contains("question") { return .question }
        if lower.contains("exclam") || lower.contains("warn") { return .warning }
        if lower.contains("right") || lower.contains("check") { return .check }
        if lower.contains("attention") || lower.contains("fire") { return .fire }
        return nil
    }

    public static func importXmindArchive(data: Data) -> XmindImportedWorkbook? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("aexus-xmind-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let zipURL = tempDir.appendingPathComponent("input.xmind")
            try data.write(to: zipURL)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            proc.arguments = ["-q", "-o", zipURL.path, "content.json", "-d", tempDir.path]
            try proc.run()
            proc.waitUntilExit()

            let contentURL = tempDir.appendingPathComponent("content.json")
            guard fm.fileExists(atPath: contentURL.path) else { return nil }
            let jsonData = try Data(contentsOf: contentURL)
            return parseXmindContentJSON(jsonData)
        } catch {
            return nil
        }
    }

    public static func parseXmindContentJSON(_ data: Data) -> XmindImportedWorkbook? {
        guard let sheets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let firstSheet = sheets.first,
              let rootDict = firstSheet["rootTopic"] as? [String: Any] else {
            return nil
        }

        func parseTopic(_ dict: [String: Any]) -> XmindImportedTopic {
            let sourceId = (dict["id"] as? String) ?? UUID().uuidString
            let title = ((dict["title"] as? String) ?? "Untitled Topic").trimmingCharacters(in: .whitespacesAndNewlines)
            var noteText = ""
            if let notesObj = dict["notes"] as? [String: Any],
               let plainObj = notesObj["plain"] as? [String: Any],
               let content = plainObj["content"] as? String {
                noteText = content
            }
            var parsedMarker: XmindTopicMarker? = nil
            if let markers = dict["markers"] as? [[String: Any]],
               let firstId = markers.first?["markerId"] as? String {
                parsedMarker = marker(fromXmindId: firstId)
            }
            let labels = (dict["labels"] as? [String]) ?? []

            var calloutText: String? = nil
            var summaryTitle: String? = nil
            var children: [XmindImportedTopic] = []
            if let childrenObj = dict["children"] as? [String: Any] {
                if let attached = childrenObj["attached"] as? [[String: Any]] {
                    children.append(contentsOf: attached.map(parseTopic))
                }
                if let detached = childrenObj["detached"] as? [[String: Any]] {
                    children.append(contentsOf: detached.map(parseTopic))
                }
                if let callouts = childrenObj["callout"] as? [[String: Any]],
                   let firstCallout = callouts.first?["title"] as? String {
                    calloutText = firstCallout
                }
                if let summaries = childrenObj["summary"] as? [[String: Any]],
                   let firstSummary = summaries.first?["title"] as? String {
                    summaryTitle = firstSummary
                }
            }
            var boundaryTitle: String? = nil
            if let boundaries = dict["boundaries"] as? [[String: Any]],
               let firstBoundary = boundaries.first {
                boundaryTitle = (firstBoundary["title"] as? String) ?? "Group"
            }

            return XmindImportedTopic(
                sourceId: sourceId,
                title: title.isEmpty ? "Untitled Topic" : title,
                noteText: noteText,
                marker: parsedMarker,
                labels: labels,
                calloutText: calloutText,
                boundaryTitle: boundaryTitle,
                summaryTitle: summaryTitle,
                children: children
            )
        }

        let root = parseTopic(rootDict)
        var relationships: [XmindImportedWorkbook.ImportedRelationship] = []
        if let rels = firstSheet["relationships"] as? [[String: Any]] {
            for r in rels {
                if let s = r["end1Id"] as? String, let t = r["end2Id"] as? String {
                    let title = (r["title"] as? String) ?? "Related"
                    relationships.append(.init(sourceTopicId: s, targetTopicId: t, title: title))
                }
            }
        }
        let sheetTitle = (firstSheet["title"] as? String) ?? root.title
        return XmindImportedWorkbook(sheetTitle: sheetTitle, rootTopic: root, relationships: relationships)
    }

    public static func importOPML(data: Data) -> XmindImportedWorkbook? {
        final class Delegate: NSObject, XMLParserDelegate {
            var docTitle: String = ""
            var readingTitle: Bool = false
            var stack: [XmindImportedTopic] = []
            var topLevel: [XmindImportedTopic] = []

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    readingTitle = true
                } else if lower == "outline" {
                    let text = (attributeDict["text"] ?? attributeDict["title"] ?? "Untitled").trimmingCharacters(in: .whitespacesAndNewlines)
                    let note = (attributeDict["_note"] ?? attributeDict["note"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    stack.append(XmindImportedTopic(title: text.isEmpty ? "Untitled" : text, noteText: note))
                }
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if readingTitle { docTitle += string }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    readingTitle = false
                } else if lower == "outline", let finished = stack.popLast() {
                    if stack.isEmpty {
                        topLevel.append(finished)
                    } else {
                        stack[stack.count - 1].children.append(finished)
                    }
                }
            }
        }

        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.topLevel.isEmpty else { return nil }

        let trimmedTitle = delegate.docTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if delegate.topLevel.count == 1, let single = delegate.topLevel.first {
            return XmindImportedWorkbook(sheetTitle: trimmedTitle.isEmpty ? single.title : trimmedTitle, rootTopic: single)
        }
        let syntheticRoot = XmindImportedTopic(
            title: trimmedTitle.isEmpty ? "Imported Outline" : trimmedTitle,
            children: delegate.topLevel
        )
        return XmindImportedWorkbook(sheetTitle: syntheticRoot.title, rootTopic: syntheticRoot)
    }
}
