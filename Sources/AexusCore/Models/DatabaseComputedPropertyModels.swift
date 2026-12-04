import Foundation

// MARK: - 4. Formula, Relation, Rollup, Timeline & Row Template Specs

/// Formatting options for computed `FormulaPropertySpec` values.
public enum FormulaResultFormat: Codable, Hashable, Sendable, Identifiable {
    case automatic
    case number(decimals: Int)
    case currency(symbol: String)
    case percent
    case progressBar
    case plainText
    case isoDate

    public var id: String {
        switch self {
        case .automatic: return "auto"
        case .number(let d): return "num:\(d)"
        case .currency(let s): return "cur:\(s)"
        case .percent: return "pct"
        case .progressBar: return "bar"
        case .plainText: return "text"
        case .isoDate: return "date"
        }
    }

    public var displayName: String {
        switch self {
        case .automatic: return "Auto"
        case .number(let d): return "Number (\(d)dp)"
        case .currency(let s): return "Currency (\(s))"
        case .percent: return "Percent"
        case .progressBar: return "Progress Bar"
        case .plainText: return "Text"
        case .isoDate: return "ISO Date"
        }
    }
}

/// Computed Notion-style formula column specification.
public struct FormulaPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var expression: String
    public var format: FormulaResultFormat
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        expression: String,
        format: FormulaResultFormat = .automatic,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.expression = expression
        self.format = format
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Cross-database (or self-referential) Relation column specification.
public struct RelationPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var targetDatabaseId: UUID
    public var allowMultiple: Bool
    public var isBidirectional: Bool
    public var reversePropertyName: String?
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        targetDatabaseId: UUID,
        allowMultiple: Bool = true,
        isBidirectional: Bool = false,
        reversePropertyName: String? = nil,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.targetDatabaseId = targetDatabaseId
        self.allowMultiple = allowMultiple
        self.isBidirectional = isBidirectional
        self.reversePropertyName = reversePropertyName
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

/// Cross-database Rollup column aggregating values across a `RelationPropertySpec`.
public struct RollupPropertySpec: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var relationPropertyId: UUID
    public var targetField: FilterFieldTarget
    public var aggregation: DatabaseSummaryFunction
    public var isVisibleInTable: Bool
    public var isVisibleInCard: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        relationPropertyId: UUID,
        targetField: FilterFieldTarget = .isCompleted,
        aggregation: DatabaseSummaryFunction = .checkedPercent,
        isVisibleInTable: Bool = true,
        isVisibleInCard: Bool = false
    ) {
        self.id = id
        self.name = name
        self.relationPropertyId = relationPropertyId
        self.targetField = targetField
        self.aggregation = aggregation
        self.isVisibleInTable = isVisibleInTable
        self.isVisibleInCard = isVisibleInCard
    }
}

// MARK: - 6. Pure Swift Safe Expression Lexer, AST Parser & Formula Evaluator

/// Typed runtime value produced by `DatabaseFormulaEvaluator`.
public enum FormulaResultValue: Equatable, Hashable, Sendable {
    case null
    case boolean(Bool)
    case number(Double)
    case text(String)
    case date(Date)
    case list([FormulaResultValue])
    case error(String)

    public var isEmptyValue: Bool {
        switch self {
        case .null: return true
        case .text(let s): return s.isEmpty
        case .list(let arr): return arr.isEmpty
        case .error: return true
        default: return false
        }
    }

    public var boolValue: Bool {
        switch self {
        case .null: return false
        case .boolean(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .text(let s): return !s.isEmpty && s.lowercased() != "false" && s != "0"
        case .date: return true
        case .list(let arr): return !arr.isEmpty
        case .error: return false
        }
    }

    public var numberValue: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .boolean(let b): return b ? 1.0 : 0.0
        case .text(let s):
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        case .date(let d):
            return d.timeIntervalSince1970
        default:
            return nil
        }
    }

    public var dateValue: Date? {
        switch self {
        case .date(let d):
            return d
        case .text(let s):
            return DatabaseFormulaEvaluator.parseFlexibleDate(s)
        case .number(let n):
            guard n.isFinite else { return nil }
            // Auto-detect milliseconds vs seconds epoch
            return n > 100_000_000_000 ? Date(timeIntervalSince1970: n / 1000.0) : Date(timeIntervalSince1970: n)
        default:
            return nil
        }
    }

    public func formatted(using format: FormulaResultFormat = .automatic) -> String {
        switch self {
        case .null:
            return ""
        case .error(let msg):
            return "#ERROR: \(msg)"
        case .boolean(let b):
            return b ? "true" : "false"
        case .text(let s):
            return s
        case .date(let d):
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: d)
        case .list(let items):
            return items.map { $0.formatted(using: .automatic) }.filter { !$0.isEmpty }.joined(separator: ", ")
        case .number(let n):
            guard n.isFinite else { return "0" }
            switch format {
            case .automatic, .plainText:
                if n.rounded() == n && abs(n) < Double(Int64.max) {
                    return String(Int64(n))
                }
                return String(format: "%.2f", n)
                    .replacingOccurrences(of: #"(\.\d*?[1-9])0+$"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"\.0+$"#, with: "", options: .regularExpression)
            case .number(let decimals):
                let clamped = min(max(0, decimals), 6)
                return String(format: "%.\(clamped)f", n)
            case .currency(let symbol):
                return "\(symbol)\(String(format: "%.2f", n))"
            case .percent, .progressBar:
                let scaled = (abs(n) <= 1.0 && n != 0 && n != 1.0) ? (n * 100.0) : (abs(n) <= 1.0 ? n * 100.0 : n)
                if scaled.rounded() == scaled {
                    return "\(Int(scaled.rounded()))%"
                }
                return String(format: "%.1f%%", scaled)
            case .isoDate:
                let d = Date(timeIntervalSince1970: n)
                return FormulaResultValue.date(d).formatted(using: .automatic)
            }
        }
    }

    public var displayText: String {
        formatted(using: .automatic)
    }
}

