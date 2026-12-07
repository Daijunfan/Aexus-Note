import Foundation

/// Pure Swift, crash-safe recursive-descent Notion Formula 2.0 Evaluator with AST caching and cycle detection.
public enum DatabaseFormulaEvaluator {
    fileprivate enum Token: Equatable, Sendable {
        case number(Double), string(String), identifier(String), op(String)
        case lparen, rparen, lbracket, rbracket, comma, question, colon, eof
    }

    fileprivate indirect enum ExprNode: Sendable {
        case literal(FormulaResultValue), identifier(String), list([ExprNode])
        case unary(String, ExprNode), binary(String, ExprNode, ExprNode)
        case ternary(ExprNode, ExprNode, ExprNode), call(String, [ExprNode])
    }

    fileprivate struct FormulaSyntaxError: Error, Sendable { let message: String }

    private static let astCache = AexusLRUCache<String, Result<ExprNode, FormulaSyntaxError>>(maxCount: 256, maxCostBytes: 4 * 1024 * 1024)
    private static let singleCharTokens: [Character: Token] = ["(": .lparen, ")": .rparen, "[": .lbracket, "]": .rbracket, ",": .comma, "?": .question, ":": .colon]
    private static let stringEscapes: [Character: Character] = ["n": "\n", "t": "\t", "r": "\r", "\"": "\"", "'": "'", "\\": "\\"]
    private static let twoCharOps: Set<String> = ["==", "!=", "<=", ">=", "&&", "||", "<>"]
    private static let oneCharOps: Set<Character> = ["+", "-", "*", "/", "%", "^", "<", ">", "=", "!"]
    private static let dateUnits: [String: (Calendar.Component, Int)] = [
        "year": (.year, 1), "years": (.year, 1), "quarter": (.month, 3), "quarters": (.month, 3),
        "month": (.month, 1), "months": (.month, 1), "week": (.day, 7), "weeks": (.day, 7),
        "hour": (.hour, 1), "hours": (.hour, 1), "minute": (.minute, 1), "minutes": (.minute, 1)
    ]

    // MARK: Public Entry Points

    public static func evaluate(
        _ expression: String,
        properties: [String: FormulaResultValue] = [:],
        now: Date = Date()
    ) -> FormulaResultValue {
        let normalizedMap = Dictionary(properties.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, latest in latest })
        return evalExpression(expression, now: now) { properties[$0] ?? normalizedMap[$0.lowercased()] ?? .null }
    }

    public static func evaluate(
        expression: String,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date(),
        visitingFormulaIds: Set<UUID> = []
    ) -> FormulaResultValue {
        evalExpression(expression, now: now) {
            resolveItemPropertyValue(
                named: $0, item: item, database: database, config: config,
                allItemsByDatabase: allItemsByDatabase, now: now, visitingFormulaIds: visitingFormulaIds
            )
        }
    }

    private static func evalExpression(_ expression: String, now: Date, lookup: (String) -> FormulaResultValue) -> FormulaResultValue {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }
        switch parsedAST(for: trimmed) {
        case .failure(let err): return .error(err.message)
        case .success(let ast): return evalNode(ast, lookupProperty: lookup, now: now)
        }
    }

    // MARK: Property Lookup Bridge

    public static func resolveItemPropertyValue(
        named rawName: String,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig,
        allItemsByDatabase: [UUID: [WorkspaceItem]],
        now: Date,
        visitingFormulaIds: Set<UUID> = []
    ) -> FormulaResultValue {
        let key = rawName.trimmingCharacters(in: .whitespacesAndNewlines), lower = key.lowercased()
        func match<T>(_ list: [T], _ name: (T) -> String) -> T? {
            list.first { name($0) == key } ?? list.first { name($0).lowercased() == lower }
        }

        if let schema = match(database.properties, \.name) {
            return formulaValue(from: item.propertyValues[schema.id], schema: schema)
        }
        if let formulaSpec = match(config.formulas, \.name) {
            guard !visitingFormulaIds.contains(formulaSpec.id) else { return .error("Circular formula") }
            var nextVisiting = visitingFormulaIds; nextVisiting.insert(formulaSpec.id)
            return evaluate(
                expression: formulaSpec.expression, item: item, database: database, config: config,
                allItemsByDatabase: allItemsByDatabase, now: now, visitingFormulaIds: nextVisiting
            )
        }
        if let rollupSpec = match(config.rollups, \.name) {
            let res = DatabaseV2QueryEngine.evaluateRollup(
                rollupSpec, forItem: item, database: database, config: config,
                allDatabasesById: [database.id: database], allItemsByDatabase: allItemsByDatabase, now: now
            )
            return res.numericValue.map { .number($0) } ?? .text(res.formattedValue)
        }

        switch lower {
        case "title", "name", "标题", "名称": return .text(item.title)
        case "notes", "description", "备注": return .text(item.notes)
        case "status", "stage", "column", "状态", "阶段":
            return .text(database.columns.first(where: { $0.id == item.columnId })?.name ?? "")
        case "priority", "优先级": return .number(Double(item.priority.rawValue))
        case "priorityname", "priority label": return .text(item.priority.displayName)
        case "completed", "done", "iscompleted", "已完成", "完成": return .boolean(item.isCompleted)
        case "flagged", "isflagged", "星标", "旗标": return .boolean(item.isFlagged)
        case "duedate", "due date", "due", "截止日期", "日期": return item.dueDate.map { .date($0) } ?? .null
        case "created", "createdat", "created time", "创建时间": return .date(item.createdAt)
        case "updated", "updatedat", "edited time", "更新时间": return .date(item.updatedAt)
        case "tags", "标签": return .list(item.tags.map { .text($0) })
        case "subtasks", "subtaskcount": return .number(Double(item.subtasks.count))
        case "completedsubtasks": return .number(Double(item.completedSubtaskCount))
        default: return .null
        }
    }

    public static func formulaValue(from propVal: PropertyValue?, schema: DatabasePropertySchema?) -> FormulaResultValue {
        guard let propVal else { return .null }
        switch propVal {
        case .text(let s), .url(let s): return s.isEmpty ? .null : .text(s)
        case .number(let n): return .number(n)
        case .checkbox(let b): return .boolean(b)
        case .date(let d): return d.map { .date($0) } ?? .null
        case .select(let optId):
            return optId.map { id in .text(schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString) } ?? .null
        case .multiSelect(let optIds):
            return .list(optIds.map { id in .text(schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString) })
        }
    }

    // MARK: AST Cache & Tokenization

    private static func parsedAST(for expression: String) -> Result<ExprNode, FormulaSyntaxError> {
        if let cached = astCache.value(forKey: expression) { return cached }
        let result: Result<ExprNode, FormulaSyntaxError>
        do {
            var parser = Parser(tokens: try tokenize(expression))
            let node = try parser.parseExpression()
            guard parser.peek() == .eof else { throw FormulaSyntaxError(message: "Unexpected token near end of formula") }
            result = .success(node)
        } catch let err as FormulaSyntaxError {
            result = .failure(err)
        } catch {
            result = .failure(FormulaSyntaxError(message: "Syntax error"))
        }

        let sourceBytes = expression.utf8.count
        if sourceBytes <= (astCache.maxCostBytes - 256) / 64 {
            astCache.insert(result, forKey: expression, costBytes: 256 + sourceBytes * 64)
        }
        return result
    }

    private static func tokenize(_ source: String) throws -> [Token] {
        var tokens: [Token] = [], i = 0
        let chars = Array(source), n = chars.count
        while i < n {
            let ch = chars[i]
            if ch.isWhitespace { i += 1; continue }
            if let tok = singleCharTokens[ch] { tokens.append(tok); i += 1; continue }

            if ch == "\"" || ch == "'" {
                let quote = ch; i += 1
                var str = "", closed = false
                while i < n {
                    let c = chars[i]
                    if c == "\\" && i + 1 < n { str.append(stringEscapes[chars[i + 1]] ?? chars[i + 1]); i += 2; continue }
                    if c == quote { closed = true; i += 1; break }
                    str.append(c); i += 1
                }
                guard closed else { throw FormulaSyntaxError(message: "Unterminated string literal") }
                tokens.append(.string(str)); continue
            }

            if ch.isNumber || (ch == "." && i + 1 < n && chars[i + 1].isNumber) {
                var numStr = "", hasDot = false
                while i < n && (chars[i].isNumber || (chars[i] == "." && !hasDot)) {
                    if chars[i] == "." { hasDot = true }
                    numStr.append(chars[i]); i += 1
                }
                guard let val = Double(numStr) else { throw FormulaSyntaxError(message: "Invalid number '\(numStr)'") }
                tokens.append(.number(val)); continue
            }

            if i + 1 < n {
                let two = String([ch, chars[i + 1]])
                if twoCharOps.contains(two) { tokens.append(.op(two == "<>" ? "!=" : two)); i += 2; continue }
            }
            if oneCharOps.contains(ch) { tokens.append(.op(ch == "=" ? "==" : String(ch))); i += 1; continue }

            if ch.isLetter || ch == "_" || ch == "$" {
                var ident = ""
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$") {
                    ident.append(chars[i]); i += 1
                }
                switch ident.lowercased() {
                case "and": tokens.append(.op("&&"))
                case "or": tokens.append(.op("||"))
                case "not" where i >= n || chars[i] != "(": tokens.append(.op("!"))
                default: tokens.append(.identifier(ident))
                }
                continue
            }
            throw FormulaSyntaxError(message: "Unexpected character '\(ch)'")
        }
        tokens.append(.eof)
        return tokens
    }

    // MARK: Recursive-Descent Parser

    private struct Parser {
        private static let binaryLevels: [Set<String>] = [
            ["||"], ["&&"], ["==", "!="], ["<", "<=", ">", ">="], ["+", "-"], ["*", "/", "%"]
        ]
        let tokens: [Token]
        var pos: Int = 0

        func peek(offset: Int = 0) -> Token { pos + offset < tokens.count ? tokens[pos + offset] : .eof }
        @discardableResult mutating func advance() -> Token { let t = peek(); if pos < tokens.count { pos += 1 }; return t }

        mutating func parseExpression() throws -> ExprNode { try parseTernary() }

        mutating func parseTernary() throws -> ExprNode {
            let cond = try parseBinary()
            guard peek() == .question else { return cond }
            advance()
            let trueBranch = try parseExpression()
            guard peek() == .colon else { throw FormulaSyntaxError(message: "Expected ':' in conditional expression") }
            advance()
            return .ternary(cond, trueBranch, try parseExpression())
        }

        mutating func parseBinary(level: Int = 0) throws -> ExprNode {
            guard level < Self.binaryLevels.count else { return try parsePower() }
            var left = try parseBinary(level: level + 1)
            while case .op(let op) = peek(), Self.binaryLevels[level].contains(op) {
                advance(); left = .binary(op, left, try parseBinary(level: level + 1))
            }
            return left
        }

        mutating func parsePower() throws -> ExprNode {
            let base = try parseUnary()
            guard peek() == .op("^") else { return base }
            advance(); return .binary("^", base, try parsePower())
        }

        mutating func parseUnary() throws -> ExprNode {
            guard case .op(let op) = peek(), op == "-" || op == "+" || op == "!" else { return try parsePrimary() }
            advance(); let operand = try parseUnary()
            return op == "+" ? operand : .unary(op, operand)
        }

        mutating func parseDelimited(until closing: Token, error: String) throws -> [ExprNode] {
            var items: [ExprNode] = []
            if peek() != closing {
                while true {
                    items.append(try parseExpression())
                    guard peek() == .comma else { break }
                    advance()
                }
            }
            guard peek() == closing else { throw FormulaSyntaxError(message: error) }
            advance(); return items
        }

        mutating func parsePrimary() throws -> ExprNode {
            switch peek() {
            case .number(let n): advance(); return .literal(.number(n))
            case .string(let s): advance(); return .literal(.text(s))
            case .lparen:
                advance(); let inner = try parseExpression()
                guard peek() == .rparen else { throw FormulaSyntaxError(message: "Expected closing ')'") }
                advance(); return inner
            case .lbracket:
                advance(); return .list(try parseDelimited(until: .rbracket, error: "Expected closing ']'"))
            case .identifier(let ident):
                advance()
                if peek() == .lparen {
                    advance(); return .call(ident, try parseDelimited(until: .rparen, error: "Expected ')' after arguments to \(ident)"))
                }
                switch ident.lowercased() {
                case "true": return .literal(.boolean(true))
                case "false": return .literal(.boolean(false))
                case "null", "nil": return .literal(.null)
                case "pi": return .literal(.number(Double.pi))
                case "e": return .literal(.number(M_E))
                default: return .identifier(ident)
                }
            default: throw FormulaSyntaxError(message: "Unexpected token in formula")
            }
        }
    }

    // MARK: AST Evaluator

    private static func evalNode(_ node: ExprNode, lookupProperty: (String) -> FormulaResultValue, now: Date) -> FormulaResultValue {
        func eval(_ n: ExprNode) -> FormulaResultValue { evalNode(n, lookupProperty: lookupProperty, now: now) }
        switch node {
        case .literal(let v): return v
        case .identifier(let name): return lookupProperty(name)
        case .list(let elements):
            var out: [FormulaResultValue] = []
            for el in elements { let v = eval(el); if case .error = v { return v }; out.append(v) }
            return .list(out)
        case .unary(let op, let sub):
            let v = eval(sub); if case .error = v { return v }
            if op == "!" { return .boolean(!v.boolValue) }
            if op == "-" { return v.numberValue.map { .number(-$0) } ?? .error("Unary '-' expects a number") }
            return v
        case .ternary(let c, let t, let f):
            let cond = eval(c); if case .error = cond { return cond }
            return eval(cond.boolValue ? t : f)
        case .binary(let op, let lhsNode, let rhsNode):
            let l = eval(lhsNode); if case .error = l { return l }
            if op == "&&" || op == "||" {
                if (op == "&&" && !l.boolValue) || (op == "||" && l.boolValue) { return .boolean(op == "||") }
                let r = eval(rhsNode); if case .error = r { return r }
                return .boolean(r.boolValue)
            }
            let r = eval(rhsNode); if case .error = r { return r }
            return evalBinary(op: op, lhs: l, rhs: r)
        case .call(let rawFn, let args):
            return evalFunctionCall(name: rawFn, args: args, lookupProperty: lookupProperty, now: now)
        }
    }

    private static func evalBinary(op: String, lhs: FormulaResultValue, rhs: FormulaResultValue) -> FormulaResultValue {
        switch op {
        case "==": return .boolean(valuesEqual(lhs, rhs))
        case "!=": return .boolean(!valuesEqual(lhs, rhs))
        case "<", "<=", ">", ">=":
            guard let cmp = compareValues(lhs, rhs) else { return .boolean(false) }
            return .boolean(op == "<" ? cmp < 0 : op == "<=" ? cmp <= 0 : op == ">" ? cmp > 0 : cmp >= 0)
        case "+":
            if case .text = lhs { return .text(lhs.displayText + rhs.displayText) }
            if case .text = rhs { return .text(lhs.displayText + rhs.displayText) }
            return .number((lhs.numberValue ?? 0) + (rhs.numberValue ?? 0))
        case "-": return .number((lhs.numberValue ?? 0) - (rhs.numberValue ?? 0))
        case "*": return .number((lhs.numberValue ?? 0) * (rhs.numberValue ?? 0))
        case "/":
            let rn = rhs.numberValue ?? 0; guard rn != 0 else { return .error("Division by zero") }
            return .number((lhs.numberValue ?? 0) / rn)
        case "%":
            let rn = rhs.numberValue ?? 0; guard rn != 0 else { return .error("Modulo by zero") }
            return .number((lhs.numberValue ?? 0).truncatingRemainder(dividingBy: rn))
        case "^":
            let p = Foundation.pow(lhs.numberValue ?? 0, rhs.numberValue ?? 0)
            return p.isFinite ? .number(p) : .error("Invalid power")
        default: return .error("Unsupported operator '\(op)'")
        }
    }

    private static func valuesEqual(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Bool {
        if case .number(let an) = a, case .number(let bn) = b { return abs(an - bn) < 1e-9 }
        if case .date(let ad) = a, case .date(let bd) = b { return abs(ad.timeIntervalSince1970 - bd.timeIntervalSince1970) < 0.001 }
        return (a.isEmptyValue && b.isEmptyValue) || a == b
    }

    private static func compareValues(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Int? {
        func isPureText(_ v: FormulaResultValue) -> Bool {
            if case .text(let s) = v { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) == nil }
            return false
        }
        if case .date(let ad) = a, let bd = b.dateValue { return ad < bd ? -1 : (ad > bd ? 1 : 0) }
        if let an = a.numberValue, let bn = b.numberValue, !(isPureText(a) && isPureText(b)) { return an < bn ? -1 : (an > bn ? 1 : 0) }
        return a.displayText.localizedStandardCompare(b.displayText).rawValue
    }

    private static func evalFunctionCall(
        name rawName: String, args: [ExprNode], lookupProperty: (String) -> FormulaResultValue, now: Date
    ) -> FormulaResultValue {
        func eval(_ n: ExprNode) -> FormulaResultValue { evalNode(n, lookupProperty: lookupProperty, now: now) }
        let fn = rawName.lowercased()

        if fn == "if" {
            guard args.count >= 2 else { return .error("if() expects 2 or 3 arguments") }
            let cond = eval(args[0]); if case .error = cond { return cond }
            return cond.boolValue ? eval(args[1]) : (args.count >= 3 ? eval(args[2]) : .null)
        }
        if fn == "ifs" {
            var idx = 0
            while idx + 1 < args.count {
                let cond = eval(args[idx]); if case .error = cond { return cond }
                if cond.boolValue { return eval(args[idx + 1]) }
                idx += 2
            }
            return idx < args.count ? eval(args[idx]) : .null
        }

        var vals: [FormulaResultValue] = []; vals.reserveCapacity(args.count)
        for arg in args { let v = eval(arg); if case .error = v { return v }; vals.append(v) }
        var n0: Double { vals.first?.numberValue ?? 0 }
        var s0: String { vals.first?.displayText ?? "" }

        switch fn {
        case "prop": return vals.first.map { lookupProperty($0.displayText) } ?? .null
        case "empty": return .boolean(vals.first?.isEmptyValue ?? true)
        case "not": return .boolean(!(vals.first?.boolValue ?? false))
        case "and": return .boolean(vals.allSatisfy(\.boolValue))
        case "or": return .boolean(vals.contains(where: \.boolValue))
        case "equal": return .boolean(vals.count >= 2 && valuesEqual(vals[0], vals[1]))
        case "unequal": return .boolean(vals.count >= 2 && !valuesEqual(vals[0], vals[1]))

        // Math
        case "add", "subtract", "multiply":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: fn == "add" ? "+" : fn == "subtract" ? "-" : "*", lhs: vals[0], rhs: vals[1])
        case "divide", "mod", "pow":
            guard vals.count >= 2 else { return .error("\(fn)() requires 2 args") }
            return evalBinary(op: fn == "divide" ? "/" : fn == "mod" ? "%" : "^", lhs: vals[0], rhs: vals[1])
        case "abs": return .number(Swift.abs(n0))
        case "floor": return .number(Foundation.floor(n0))
        case "ceil": return .number(Foundation.ceil(n0))
        case "round":
            let places = vals.count >= 2 ? Int(vals[1].numberValue ?? 0) : 0
            let factor = Foundation.pow(10.0, Double(min(max(0, places), 8)))
            return .number((n0 * factor).rounded() / factor)
        case "sqrt": return n0 >= 0 ? .number(Foundation.sqrt(n0)) : .error("sqrt() of negative number")
        case "cbrt": return .number(Foundation.cbrt(n0))
        case "exp": return .number(Foundation.exp(n0))
        case "ln", "log10", "log2":
            guard n0 > 0 else { return .error("\(fn)() requires positive number") }
            return .number(fn == "ln" ? Foundation.log(n0) : fn == "log10" ? Foundation.log10(n0) : Foundation.log2(n0))
        case "sign": return .number(n0 > 0 ? 1 : (n0 < 0 ? -1 : 0))
        case "pi": return .number(Double.pi)
        case "e": return .number(M_E)
        case "tonumber": return .number(n0)
        case "min", "max", "sum", "avg", "mean", "median":
            let nums = flattenNumbers(vals); guard !nums.isEmpty else { return .number(0) }
            switch fn {
            case "min": return .number(nums.min() ?? 0)
            case "max": return .number(nums.max() ?? 0)
            case "sum": return .number(nums.reduce(0, +))
            case "avg", "mean": return .number(nums.reduce(0, +) / Double(nums.count))
            default:
                let sorted = nums.sorted(), mid = sorted.count / 2
                return .number(sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0)
            }

        // Strings & Lists
        case "format", "tostring": return .text(s0)
        case "concat", "join":
            if fn == "join", vals.count >= 2, case .list(let arr) = vals[0] {
                return .text(arr.map(\.displayText).joined(separator: vals[1].displayText))
            }
            return .text(vals.map(\.displayText).joined())
        case "length":
            guard let first = vals.first else { return .number(0) }
            if case .list(let arr) = first { return .number(Double(arr.count)) }
            return .number(Double(first.displayText.count))
        case "lower": return .text(s0.lowercased())
        case "upper": return .text(s0.uppercased())
        case "trim": return .text(s0.trimmingCharacters(in: .whitespacesAndNewlines))
        case "contains":
            guard vals.count >= 2 else { return .boolean(false) }
            if case .list(let arr) = vals[0] {
                let needle = vals[1].displayText.lowercased()
                return .boolean(arr.contains { $0.displayText.lowercased() == needle })
            }
            return .boolean(s0.localizedCaseInsensitiveContains(vals[1].displayText))
        case "startswith", "endswith":
            guard vals.count >= 2 else { return .boolean(false) }
            let a = s0.lowercased(), b = vals[1].displayText.lowercased()
            return .boolean(fn == "startswith" ? a.hasPrefix(b) : a.hasSuffix(b))
        case "replace", "replaceall":
            guard vals.count >= 3 else { return .text(s0) }
            let target = vals[1].displayText, replacement = vals[2].displayText
            guard !target.isEmpty else { return .text(s0) }
            if fn == "replace" { return .text(s0.range(of: target).map { s0.replacingCharacters(in: $0, with: replacement) } ?? s0) }
            return .text(s0.replacingOccurrences(of: target, with: replacement))
        case "substring", "slice":
            guard vals.first != nil else { return .text("") }
            let chars = Array(s0), start = max(0, min(chars.count, Int(vals.count >= 2 ? (vals[1].numberValue ?? 0) : 0)))
            let rawEnd = vals.count >= 3 ? Int(vals[2].numberValue ?? Double(chars.count)) : chars.count
            let end = max(start, min(chars.count, (fn == "slice" && vals.count >= 3 && rawEnd < 0) ? chars.count + rawEnd : rawEnd))
            return .text(String(chars[start..<end]))
        case "repeat":
            guard vals.count >= 2 else { return .text("") }
            return .text(String(repeating: s0, count: max(0, min(500, Int(vals[1].numberValue ?? 0)))))
        case "split":
            guard vals.count >= 2 else { return .list([.text(s0)]) }
            let sep = vals[1].displayText
            return .list(sep.isEmpty ? s0.map { .text(String($0)) } : s0.components(separatedBy: sep).map { .text($0) })
        case "test":
            guard vals.count >= 2, let regex = try? NSRegularExpression(pattern: vals[1].displayText) else { return .boolean(false) }
            return .boolean(regex.firstMatch(in: s0, range: NSRange(s0.startIndex..<s0.endIndex, in: s0)) != nil)
        case "at":
            guard vals.count >= 2, case .list(let arr) = vals[0], !arr.isEmpty else { return .null }
            let rawIdx = Int(vals[1].numberValue ?? 0), resolved = rawIdx < 0 ? arr.count + rawIdx : rawIdx
            return arr.indices.contains(resolved) ? arr[resolved] : .null
        case "first", "last":
            if case .list(let arr) = vals.first { return (fn == "first" ? arr.first : arr.last) ?? .null }
            return (fn == "first" ? vals.first : vals.last) ?? .null
        case "reverse":
            if case .list(let arr) = vals.first { return .list(Array(arr.reversed())) }
            return .text(String(s0.reversed()))
        case "unique":
            guard case .list(let arr) = vals.first else { return .list([]) }
            var seen = Set<FormulaResultValue>()
            return .list(arr.filter { seen.insert($0).inserted })
        case "includes":
            guard vals.count >= 2, case .list(let arr) = vals[0] else { return .boolean(false) }
            return .boolean(arr.contains { valuesEqual($0, vals[1]) })

        // Dates
        case "now": return .date(now)
        case "today": return .date(Calendar.current.startOfDay(for: now))
        case "parsedate": return vals.first?.dateValue.map { .date($0) } ?? .null
        case "dateadd", "datesubtract":
            guard vals.count >= 3, let baseDate = vals[0].dateValue else { return .null }
            let rawAmount = Int(vals[1].numberValue ?? 0), amount = fn == "datesubtract" ? -rawAmount : rawAmount
            let (comp, mult) = dateUnits[vals[2].displayText.lowercased()] ?? (.day, 1)
            return .date(Calendar.current.date(byAdding: comp, value: amount * mult, to: baseDate) ?? baseDate)
        case "datebetween":
            guard vals.count >= 3, let d1 = vals[0].dateValue, let d2 = vals[1].dateValue else { return .number(0) }
            let cal = Calendar.current
            func dayDiff() -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: d2), to: cal.startOfDay(for: d1)).day ?? 0 }
            switch vals[2].displayText.lowercased() {
            case "year", "years": return .number(Double(cal.dateComponents([.year], from: d2, to: d1).year ?? 0))
            case "month", "months": return .number(Double(cal.dateComponents([.month], from: d2, to: d1).month ?? 0))
            case "week", "weeks": return .number(Double(dayDiff() / 7))
            case "hour", "hours": return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 3600.0))
            case "minute", "minutes": return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 60.0))
            default: return .number(Double(dayDiff()))
            }
        case "formatdate":
            guard let d = vals.first?.dateValue else { return .text("") }
            let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = (vals.count >= 2 ? vals[1].displayText : "YYYY-MM-DD")
                .replacingOccurrences(of: "YYYY", with: "yyyy").replacingOccurrences(of: "DD", with: "dd")
            return .text(df.string(from: d))
        case "year", "month", "day", "date":
            guard let d = vals.first?.dateValue else { return .number(0) }
            let comp: Calendar.Component = fn == "year" ? .year : fn == "month" ? .month : .day
            return .number(Double(Calendar.current.component(comp, from: d)))
        case "timestamp":
            return .number(vals.first?.dateValue.map { Foundation.floor($0.timeIntervalSince1970 * 1000.0) } ?? 0)
        case "fromtimestamp":
            return vals.first?.numberValue.map { .date(Date(timeIntervalSince1970: $0 / 1000.0)) } ?? .null
        default: return .error("Unknown function '\(rawName)'")
        }
    }

    private static func flattenNumbers(_ values: [FormulaResultValue]) -> [Double] {
        values.flatMap { v -> [Double] in
            if case .list(let arr) = v { return flattenNumbers(arr) }
            return v.numberValue.map { [$0] } ?? []
        }
    }

    public static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let parsed = ISO8601DateFormatter().date(from: trimmed) { return parsed }
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX")
        for pat in ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy-MM-dd HH:mm", "MMM d, yyyy"] {
            df.dateFormat = pat
            if let parsed = df.date(from: trimmed) { return parsed }
        }
        return nil
    }
}
