import Foundation

/// Pure Swift, crash-safe recursive-descent Notion Formula 2.0 Evaluator with AST caching and cycle detection.
public enum DatabaseFormulaEvaluator {
    // MARK: AST & Lexer Types

    fileprivate enum Token: Equatable, Sendable {
        case number(Double)
        case string(String)
        case identifier(String)
        case op(String)
        case lparen
        case rparen
        case lbracket
        case rbracket
        case comma
        case question
        case colon
        case eof
    }

    fileprivate indirect enum ExprNode: Sendable {
        case literal(FormulaResultValue)
        case identifier(String)
        case list([ExprNode])
        case unary(String, ExprNode)
        case binary(String, ExprNode, ExprNode)
        case ternary(ExprNode, ExprNode, ExprNode)
        case call(String, [ExprNode])
    }

    private static let astCache = AexusLRUCache<String, Result<ExprNode, FormulaSyntaxError>>(
        maxCount: 256, maxCostBytes: 4 * 1024 * 1024
    )

    fileprivate struct FormulaSyntaxError: Error, Sendable {
        let message: String
    }

    // MARK: Public Entry Points

    /// Standalone expression evaluation against an arbitrary named property map (ideal for unit tests & previews).
    public static func evaluate(
        _ expression: String,
        properties: [String: FormulaResultValue] = [:],
        now: Date = Date()
    ) -> FormulaResultValue {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }

        switch parsedAST(for: trimmed) {
        case .failure(let err):
            return .error(err.message)
        case .success(let ast):
            let normalizedMap = Dictionary(
                properties.map { ($0.key.lowercased(), $0.value) },
                uniquingKeysWith: { _, latest in latest }
            )
            return evalNode(
                ast,
                lookupProperty: { rawName in
                    properties[rawName] ?? normalizedMap[rawName.lowercased()] ?? .null
                },
                now: now
            )
        }
    }

    /// Evaluates a formula expression for a specific `WorkspaceItem` inside a `WorkspaceDatabase`,
    /// resolving built-in fields, custom properties, sibling formulas (with cycle protection), and rollups.
    public static func evaluate(
        expression: String,
        item: WorkspaceItem,
        database: WorkspaceDatabase,
        config: DatabaseAdvancedConfig = DatabaseAdvancedConfig(),
        allItemsByDatabase: [UUID: [WorkspaceItem]] = [:],
        now: Date = Date(),
        visitingFormulaIds: Set<UUID> = []
    ) -> FormulaResultValue {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }

        switch parsedAST(for: trimmed) {
        case .failure(let err):
            return .error(err.message)
        case .success(let ast):
            return evalNode(
                ast,
                lookupProperty: { propName in
                    resolveItemPropertyValue(
                        named: propName,
                        item: item,
                        database: database,
                        config: config,
                        allItemsByDatabase: allItemsByDatabase,
                        now: now,
                        visitingFormulaIds: visitingFormulaIds
                    )
                },
                now: now
            )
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
        let key = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = key.lowercased()

        // 1. Custom property exact or case-insensitive match
        if let schema = database.properties.first(where: { $0.name == key })
            ?? database.properties.first(where: { $0.name.lowercased() == lower }) {
            return formulaValue(from: item.propertyValues[schema.id], schema: schema)
        }

        // 2. Sibling formula column (with cycle guard)
        if let formulaSpec = config.formulas.first(where: { $0.name == key })
            ?? config.formulas.first(where: { $0.name.lowercased() == lower }) {
            guard !visitingFormulaIds.contains(formulaSpec.id) else {
                return .error("Circular formula")
            }
            var nextVisiting = visitingFormulaIds
            nextVisiting.insert(formulaSpec.id)
            return evaluate(
                expression: formulaSpec.expression,
                item: item,
                database: database,
                config: config,
                allItemsByDatabase: allItemsByDatabase,
                now: now,
                visitingFormulaIds: nextVisiting
            )
        }

        // 3. Rollup column
        if let rollupSpec = config.rollups.first(where: { $0.name == key })
            ?? config.rollups.first(where: { $0.name.lowercased() == lower }) {
            let rollupRes = DatabaseV2QueryEngine.evaluateRollup(
                rollupSpec,
                forItem: item,
                database: database,
                config: config,
                allDatabasesById: [database.id: database],
                allItemsByDatabase: allItemsByDatabase,
                now: now
            )
            if let num = rollupRes.numericValue {
                return .number(num)
            }
            return .text(rollupRes.formattedValue)
        }

        // 4. Built-in fields
        switch lower {
        case "title", "name", "标题", "名称":
            return .text(item.title)
        case "notes", "description", "备注":
            return .text(item.notes)
        case "status", "stage", "column", "状态", "阶段":
            let colName = database.columns.first(where: { $0.id == item.columnId })?.name ?? ""
            return .text(colName)
        case "priority", "优先级":
            return .number(Double(item.priority.rawValue))
        case "priorityname", "priority label":
            return .text(item.priority.displayName)
        case "completed", "done", "iscompleted", "已完成", "完成":
            return .boolean(item.isCompleted)
        case "flagged", "isflagged", "星标", "旗标":
            return .boolean(item.isFlagged)
        case "duedate", "due date", "due", "截止日期", "日期":
            if let due = item.dueDate {
                return .date(due)
            }
            return .null
        case "created", "createdat", "created time", "创建时间":
            return .date(item.createdAt)
        case "updated", "updatedat", "edited time", "更新时间":
            return .date(item.updatedAt)
        case "tags", "标签":
            return .list(item.tags.map { .text($0) })
        case "subtasks", "subtaskcount":
            return .number(Double(item.subtasks.count))
        case "completedsubtasks":
            return .number(Double(item.completedSubtaskCount))
        default:
            return .null
        }
    }

    public static func formulaValue(from propVal: PropertyValue?, schema: DatabasePropertySchema?) -> FormulaResultValue {
        guard let propVal else { return .null }
        switch propVal {
        case .text(let s), .url(let s):
            return s.isEmpty ? .null : .text(s)
        case .number(let n):
            return .number(n)
        case .checkbox(let b):
            return .boolean(b)
        case .date(let d):
            return d.map { .date($0) } ?? .null
        case .select(let optId):
            guard let optId else { return .null }
            let label = schema?.options.first(where: { $0.id == optId })?.label ?? optId.uuidString
            return .text(label)
        case .multiSelect(let optIds):
            let labels = optIds.map { id in
                schema?.options.first(where: { $0.id == id })?.label ?? id.uuidString
            }
            return .list(labels.map { .text($0) })
        }
    }

    // MARK: AST Cache & Tokenization

    private static func parsedAST(for expression: String) -> Result<ExprNode, FormulaSyntaxError> {
        if let cached = astCache.value(forKey: expression) {
            return cached
        }

        let result: Result<ExprNode, FormulaSyntaxError>
        do {
            let tokens = try tokenize(expression)
            var parser = Parser(tokens: tokens)
            let node = try parser.parseExpression()
            if parser.peek() != .eof {
                throw FormulaSyntaxError(message: "Unexpected token near end of formula")
            }
            result = .success(node)
        } catch let err as FormulaSyntaxError {
            result = .failure(err)
        } catch {
            result = .failure(FormulaSyntaxError(message: "Syntax error"))
        }

        // Full expression keys prevent hash collisions; parsing stays outside the cache lock.
        // The estimate includes source text, AST boxes and token-derived strings.
        let sourceBytes = expression.utf8.count
        let overhead = 256
        let bytesPerSourceByte = 64
        if sourceBytes <= (astCache.maxCostBytes - overhead) / bytesPerSourceByte {
            astCache.insert(
                result, forKey: expression,
                costBytes: overhead + sourceBytes * bytesPerSourceByte
            )
        }
        return result
    }

    private static func tokenize(_ source: String) throws -> [Token] {
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        let n = chars.count

        while i < n {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }

            if ch == "(" { tokens.append(.lparen); i += 1; continue }
            if ch == ")" { tokens.append(.rparen); i += 1; continue }
            if ch == "[" { tokens.append(.lbracket); i += 1; continue }
            if ch == "]" { tokens.append(.rbracket); i += 1; continue }
            if ch == "," { tokens.append(.comma); i += 1; continue }
            if ch == "?" { tokens.append(.question); i += 1; continue }
            if ch == ":" { tokens.append(.colon); i += 1; continue }

            // String literal ('...' or "...")
            if ch == "\"" || ch == "'" {
                let quote = ch
                i += 1
                var str = ""
                var closed = false
                while i < n {
                    let c = chars[i]
                    if c == "\\" && i + 1 < n {
                        let next = chars[i + 1]
                        switch next {
                        case "n": str.append("\n")
                        case "t": str.append("\t")
                        case "r": str.append("\r")
                        case "\"": str.append("\"")
                        case "'": str.append("'")
                        case "\\": str.append("\\")
                        default: str.append(next)
                        }
                        i += 2
                        continue
                    }
                    if c == quote {
                        closed = true
                        i += 1
                        break
                    }
                    str.append(c)
                    i += 1
                }
                if !closed {
                    throw FormulaSyntaxError(message: "Unterminated string literal")
                }
                tokens.append(.string(str))
                continue
            }

            // Number literal
            if ch.isNumber || (ch == "." && i + 1 < n && chars[i + 1].isNumber) {
                var numStr = ""
                var hasDot = false
                while i < n {
                    let c = chars[i]
                    if c.isNumber {
                        numStr.append(c)
                        i += 1
                    } else if c == "." && !hasDot {
                        hasDot = true
                        numStr.append(c)
                        i += 1
                    } else {
                        break
                    }
                }
                guard let val = Double(numStr) else {
                    throw FormulaSyntaxError(message: "Invalid number '\(numStr)'")
                }
                tokens.append(.number(val))
                continue
            }

            // Multi-char operators
            if i + 1 < n {
                let two = String([ch, chars[i + 1]])
                if ["==", "!=", "<=", ">=", "&&", "||", "<>"].contains(two) {
                    tokens.append(.op(two == "<>" ? "!=" : two))
                    i += 2
                    continue
                }
            }

            // Single-char operators
            if ["+", "-", "*", "/", "%", "^", "<", ">", "=", "!"].contains(String(ch)) {
                let s = String(ch)
                tokens.append(.op(s == "=" ? "==" : s))
                i += 1
                continue
            }

            // Identifier / keyword (`and`, `or`, `not`, `true`, `false`, `null`, function names)
            if ch.isLetter || ch == "_" || ch == "$" {
                var ident = ""
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "$") {
                    ident.append(chars[i])
                    i += 1
                }
                let lower = ident.lowercased()
                if lower == "and" {
                    tokens.append(.op("&&"))
                } else if lower == "or" {
                    tokens.append(.op("||"))
                } else if lower == "not" && (i >= n || chars[i] != "(") {
                    tokens.append(.op("!"))
                } else {
                    tokens.append(.identifier(ident))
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
        let tokens: [Token]
        var pos: Int = 0

        func peek(offset: Int = 0) -> Token {
            let idx = pos + offset
            return idx < tokens.count ? tokens[idx] : .eof
        }

        @discardableResult
        mutating func advance() -> Token {
            let current = peek()
            if pos < tokens.count { pos += 1 }
            return current
        }

        mutating func parseExpression() throws -> ExprNode {
            try parseTernary()
        }

        mutating func parseTernary() throws -> ExprNode {
            let cond = try parseLogicalOr()
            if peek() == .question {
                advance()
                let trueBranch = try parseExpression()
                guard peek() == .colon else {
                    throw FormulaSyntaxError(message: "Expected ':' in conditional expression")
                }
                advance()
                let falseBranch = try parseExpression()
                return .ternary(cond, trueBranch, falseBranch)
            }
            return cond
        }

        mutating func parseLogicalOr() throws -> ExprNode {
            var left = try parseLogicalAnd()
            while peek() == .op("||") {
                advance()
                let right = try parseLogicalAnd()
                left = .binary("||", left, right)
            }
            return left
        }

        mutating func parseLogicalAnd() throws -> ExprNode {
            var left = try parseEquality()
            while peek() == .op("&&") {
                advance()
                let right = try parseEquality()
                left = .binary("&&", left, right)
            }
            return left
        }

        mutating func parseEquality() throws -> ExprNode {
            var left = try parseComparison()
            while case .op(let op) = peek(), op == "==" || op == "!=" {
                advance()
                let right = try parseComparison()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseComparison() throws -> ExprNode {
            var left = try parseAdditive()
            while case .op(let op) = peek(), ["<", "<=", ">", ">="].contains(op) {
                advance()
                let right = try parseAdditive()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseAdditive() throws -> ExprNode {
            var left = try parseMultiplicative()
            while case .op(let op) = peek(), op == "+" || op == "-" {
                advance()
                let right = try parseMultiplicative()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parseMultiplicative() throws -> ExprNode {
            var left = try parsePower()
            while case .op(let op) = peek(), op == "*" || op == "/" || op == "%" {
                advance()
                let right = try parsePower()
                left = .binary(op, left, right)
            }
            return left
        }

        mutating func parsePower() throws -> ExprNode {
            let base = try parseUnary()
            if peek() == .op("^") {
                advance()
                let exp = try parsePower()
                return .binary("^", base, exp)
            }
            return base
        }

        mutating func parseUnary() throws -> ExprNode {
            if case .op(let op) = peek(), op == "-" || op == "+" || op == "!" {
                advance()
                let operand = try parseUnary()
                return op == "+" ? operand : .unary(op, operand)
            }
            return try parsePrimary()
        }

        mutating func parsePrimary() throws -> ExprNode {
            switch peek() {
            case .number(let n):
                advance()
                return .literal(.number(n))

            case .string(let s):
                advance()
                return .literal(.text(s))

            case .lparen:
                advance()
                let inner = try parseExpression()
                guard peek() == .rparen else {
                    throw FormulaSyntaxError(message: "Expected closing ')'")
                }
                advance()
                return inner

            case .lbracket:
                advance()
                var items: [ExprNode] = []
                if peek() != .rbracket {
                    while true {
                        items.append(try parseExpression())
                        if peek() == .comma {
                            advance()
                        } else {
                            break
                        }
                    }
                }
                guard peek() == .rbracket else {
                    throw FormulaSyntaxError(message: "Expected closing ']'")
                }
                advance()
                return .list(items)

            case .identifier(let ident):
                advance()
                if peek() == .lparen {
                    advance()
                    var args: [ExprNode] = []
                    if peek() != .rparen {
                        while true {
                            args.append(try parseExpression())
                            if peek() == .comma {
                                advance()
                            } else {
                                break
                            }
                        }
                    }
                    guard peek() == .rparen else {
                        throw FormulaSyntaxError(message: "Expected ')' after arguments to \(ident)")
                    }
                    advance()
                    return .call(ident, args)
                }
                let lower = ident.lowercased()
                if lower == "true" { return .literal(.boolean(true)) }
                if lower == "false" { return .literal(.boolean(false)) }
                if lower == "null" || lower == "nil" { return .literal(.null) }
                if lower == "pi" { return .literal(.number(Double.pi)) }
                if lower == "e" { return .literal(.number(M_E)) }
                return .identifier(ident)

            default:
                throw FormulaSyntaxError(message: "Unexpected token in formula")
            }
        }
    }

    // MARK: AST Evaluator

    private static func evalNode(
        _ node: ExprNode,
        lookupProperty: (String) -> FormulaResultValue,
        now: Date
    ) -> FormulaResultValue {
        switch node {
        case .literal(let v):
            return v

        case .identifier(let name):
            return lookupProperty(name)

        case .list(let elements):
            var evaluated: [FormulaResultValue] = []
            for el in elements {
                let v = evalNode(el, lookupProperty: lookupProperty, now: now)
                if case .error = v { return v }
                evaluated.append(v)
            }
            return .list(evaluated)

        case .unary(let op, let sub):
            let v = evalNode(sub, lookupProperty: lookupProperty, now: now)
            if case .error = v { return v }
            if op == "!" {
                return .boolean(!v.boolValue)
            }
            if op == "-" {
                guard let num = v.numberValue else {
                    return .error("Unary '-' expects a number")
                }
                return .number(-num)
            }
            return v

        case .ternary(let condNode, let tNode, let fNode):
            let cond = evalNode(condNode, lookupProperty: lookupProperty, now: now)
            if case .error = cond { return cond }
            return cond.boolValue
                ? evalNode(tNode, lookupProperty: lookupProperty, now: now)
                : evalNode(fNode, lookupProperty: lookupProperty, now: now)

        case .binary(let op, let lhsNode, let rhsNode):
            if op == "&&" {
                let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = l { return l }
                if !l.boolValue { return .boolean(false) }
                let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = r { return r }
                return .boolean(r.boolValue)
            }
            if op == "||" {
                let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = l { return l }
                if l.boolValue { return .boolean(true) }
                let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
                if case .error = r { return r }
                return .boolean(r.boolValue)
            }

            let l = evalNode(lhsNode, lookupProperty: lookupProperty, now: now)
            if case .error = l { return l }
            let r = evalNode(rhsNode, lookupProperty: lookupProperty, now: now)
            if case .error = r { return r }

            return evalBinary(op: op, lhs: l, rhs: r)

        case .call(let rawFn, let args):
            return evalFunctionCall(
                name: rawFn,
                args: args,
                lookupProperty: lookupProperty,
                now: now
            )
        }
    }

    private static func evalBinary(op: String, lhs: FormulaResultValue, rhs: FormulaResultValue) -> FormulaResultValue {
        switch op {
        case "==":
            return .boolean(valuesEqual(lhs, rhs))
        case "!=":
            return .boolean(!valuesEqual(lhs, rhs))
        case "<", "<=", ">", ">=":
            guard let cmp = compareValues(lhs, rhs) else {
                return .boolean(false)
            }
            switch op {
            case "<": return .boolean(cmp < 0)
            case "<=": return .boolean(cmp <= 0)
            case ">": return .boolean(cmp > 0)
            case ">=": return .boolean(cmp >= 0)
            default: return .boolean(false)
            }
        case "+":
            if case .text = lhs {
                return .text(lhs.displayText + rhs.displayText)
            }
            if case .text = rhs {
                return .text(lhs.displayText + rhs.displayText)
            }
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln + rn)
        case "-":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln - rn)
        case "*":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            return .number(ln * rn)
        case "/":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            guard rn != 0 else { return .error("Division by zero") }
            return .number(ln / rn)
        case "%":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            guard rn != 0 else { return .error("Modulo by zero") }
            return .number(ln.truncatingRemainder(dividingBy: rn))
        case "^":
            let ln = lhs.numberValue ?? 0
            let rn = rhs.numberValue ?? 0
            let p = Foundation.pow(ln, rn)
            return p.isFinite ? .number(p) : .error("Invalid power")
        default:
            return .error("Unsupported operator '\(op)'")
        }
    }

    private static func valuesEqual(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Bool {
        if case .number(let an) = a, case .number(let bn) = b {
            return abs(an - bn) < 1e-9
        }
        if case .date(let ad) = a, case .date(let bd) = b {
            return abs(ad.timeIntervalSince1970 - bd.timeIntervalSince1970) < 0.001
        }
        if a.isEmptyValue && b.isEmptyValue {
            return true
        }
        return a == b
    }

    private static func compareValues(_ a: FormulaResultValue, _ b: FormulaResultValue) -> Int? {
        if case .date(let ad) = a, let bd = b.dateValue {
            if ad < bd { return -1 }
            if ad > bd { return 1 }
            return 0
        }
        if let an = a.numberValue, let bn = b.numberValue,
           !(isPureText(a) && isPureText(b)) {
            if an < bn { return -1 }
            if an > bn { return 1 }
            return 0
        }
        let cmp = a.displayText.localizedStandardCompare(b.displayText)
        switch cmp {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
    }

    private static func isPureText(_ v: FormulaResultValue) -> Bool {
        if case .text(let s) = v {
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) == nil
        }
        return false
    }

    private static func evalFunctionCall(
        name rawName: String,
        args: [ExprNode],
        lookupProperty: (String) -> FormulaResultValue,
        now: Date
    ) -> FormulaResultValue {
        let fn = rawName.lowercased()

        // Lazy / short-circuiting special forms
        if fn == "if" {
            guard args.count >= 2 else { return .error("if() expects 2 or 3 arguments") }
            let cond = evalNode(args[0], lookupProperty: lookupProperty, now: now)
            if case .error = cond { return cond }
            if cond.boolValue {
                return evalNode(args[1], lookupProperty: lookupProperty, now: now)
            } else if args.count >= 3 {
                return evalNode(args[2], lookupProperty: lookupProperty, now: now)
            }
            return .null
        }

        if fn == "ifs" {
            guard !args.isEmpty else { return .null }
            var idx = 0
            while idx + 1 < args.count {
                let cond = evalNode(args[idx], lookupProperty: lookupProperty, now: now)
                if case .error = cond { return cond }
                if cond.boolValue {
                    return evalNode(args[idx + 1], lookupProperty: lookupProperty, now: now)
                }
                idx += 2
            }
            if idx < args.count {
                return evalNode(args[idx], lookupProperty: lookupProperty, now: now)
            }
            return .null
        }

        // Eagerly evaluate remaining arguments
        var vals: [FormulaResultValue] = []
        vals.reserveCapacity(args.count)
        for arg in args {
            let v = evalNode(arg, lookupProperty: lookupProperty, now: now)
            if case .error = v { return v }
            vals.append(v)
        }

        switch fn {
        case "prop":
            guard let first = vals.first else { return .null }
            return lookupProperty(first.displayText)

        case "empty":
            guard let first = vals.first else { return .boolean(true) }
            return .boolean(first.isEmptyValue)

        case "not":
            guard let first = vals.first else { return .boolean(true) }
            return .boolean(!first.boolValue)

        case "and":
            return .boolean(vals.allSatisfy(\.boolValue))

        case "or":
            return .boolean(vals.contains(where: \.boolValue))

        case "equal":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(valuesEqual(vals[0], vals[1]))

        case "unequal":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(!valuesEqual(vals[0], vals[1]))

        // Math
        case "add":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "+", lhs: vals[0], rhs: vals[1])

        case "subtract":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "-", lhs: vals[0], rhs: vals[1])

        case "multiply":
            guard vals.count >= 2 else { return .number(0) }
            return evalBinary(op: "*", lhs: vals[0], rhs: vals[1])

        case "divide":
            guard vals.count >= 2 else { return .error("divide() requires 2 args") }
            return evalBinary(op: "/", lhs: vals[0], rhs: vals[1])

        case "mod":
            guard vals.count >= 2 else { return .error("mod() requires 2 args") }
            return evalBinary(op: "%", lhs: vals[0], rhs: vals[1])

        case "pow":
            guard vals.count >= 2 else { return .error("pow() requires 2 args") }
            return evalBinary(op: "^", lhs: vals[0], rhs: vals[1])

        case "abs":
            return .number(Swift.abs(vals.first?.numberValue ?? 0))

        case "floor":
            return .number(Foundation.floor(vals.first?.numberValue ?? 0))

        case "ceil":
            return .number(Foundation.ceil(vals.first?.numberValue ?? 0))

        case "round":
            let x = vals.first?.numberValue ?? 0
            let places = vals.count >= 2 ? Int(vals[1].numberValue ?? 0) : 0
            let factor = Foundation.pow(10.0, Double(min(max(0, places), 8)))
            return .number((x * factor).rounded() / factor)

        case "sqrt":
            let x = vals.first?.numberValue ?? 0
            guard x >= 0 else { return .error("sqrt() of negative number") }
            return .number(Foundation.sqrt(x))

        case "cbrt":
            let x = vals.first?.numberValue ?? 0
            return .number(Foundation.cbrt(x))

        case "exp":
            return .number(Foundation.exp(vals.first?.numberValue ?? 0))

        case "ln":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("ln() requires positive number") }
            return .number(Foundation.log(x))

        case "log10":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("log10() requires positive number") }
            return .number(Foundation.log10(x))

        case "log2":
            let x = vals.first?.numberValue ?? 0
            guard x > 0 else { return .error("log2() requires positive number") }
            return .number(Foundation.log2(x))

        case "sign":
            let x = vals.first?.numberValue ?? 0
            return .number(x > 0 ? 1 : (x < 0 ? -1 : 0))

        case "pi":
            return .number(Double.pi)

        case "e":
            return .number(M_E)

        case "tonumber":
            return .number(vals.first?.numberValue ?? 0)

        case "min", "max", "sum", "avg", "mean", "median":
            let numbers = flattenNumbers(vals)
            guard !numbers.isEmpty else { return .number(0) }
            switch fn {
            case "min": return .number(numbers.min() ?? 0)
            case "max": return .number(numbers.max() ?? 0)
            case "sum": return .number(numbers.reduce(0, +))
            case "avg", "mean": return .number(numbers.reduce(0, +) / Double(numbers.count))
            case "median":
                let sorted = numbers.sorted()
                let mid = sorted.count / 2
                if sorted.count % 2 == 1 {
                    return .number(sorted[mid])
                }
                return .number((sorted[mid - 1] + sorted[mid]) / 2.0)
            default:
                return .number(0)
            }

        // Strings
        case "format", "tostring":
            return .text(vals.first?.displayText ?? "")

        case "concat", "join":
            if fn == "join", vals.count >= 2, case .list(let arr) = vals[0] {
                let sep = vals[1].displayText
                return .text(arr.map(\.displayText).joined(separator: sep))
            }
            return .text(vals.map(\.displayText).joined())

        case "length":
            if let first = vals.first {
                if case .list(let arr) = first { return .number(Double(arr.count)) }
                return .number(Double(first.displayText.count))
            }
            return .number(0)

        case "lower":
            return .text((vals.first?.displayText ?? "").lowercased())

        case "upper":
            return .text((vals.first?.displayText ?? "").uppercased())

        case "trim":
            return .text((vals.first?.displayText ?? "").trimmingCharacters(in: .whitespacesAndNewlines))

        case "contains":
            guard vals.count >= 2 else { return .boolean(false) }
            if case .list(let arr) = vals[0] {
                let needle = vals[1].displayText.lowercased()
                return .boolean(arr.contains { $0.displayText.lowercased() == needle })
            }
            return .boolean(vals[0].displayText.localizedCaseInsensitiveContains(vals[1].displayText))

        case "startswith":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(vals[0].displayText.lowercased().hasPrefix(vals[1].displayText.lowercased()))

        case "endswith":
            guard vals.count >= 2 else { return .boolean(false) }
            return .boolean(vals[0].displayText.lowercased().hasSuffix(vals[1].displayText.lowercased()))

        case "replace", "replaceall":
            guard vals.count >= 3 else { return .text(vals.first?.displayText ?? "") }
            let src = vals[0].displayText
            let target = vals[1].displayText
            let replacement = vals[2].displayText
            guard !target.isEmpty else { return .text(src) }
            if fn == "replace" {
                if let r = src.range(of: target) {
                    return .text(src.replacingCharacters(in: r, with: replacement))
                }
                return .text(src)
            }
            return .text(src.replacingOccurrences(of: target, with: replacement))

        case "substring", "slice":
            guard let first = vals.first else { return .text("") }
            let chars = Array(first.displayText)
            let start = max(0, min(chars.count, Int(vals.count >= 2 ? (vals[1].numberValue ?? 0) : 0)))
            let end: Int
            if vals.count >= 3 {
                if fn == "substring" {
                    end = max(start, min(chars.count, Int(vals[2].numberValue ?? Double(chars.count))))
                } else {
                    let rawEnd = Int(vals[2].numberValue ?? Double(chars.count))
                    end = max(start, min(chars.count, rawEnd < 0 ? chars.count + rawEnd : rawEnd))
                }
            } else {
                end = chars.count
            }
            return .text(String(chars[start..<end]))

        case "repeat":
            guard vals.count >= 2 else { return .text("") }
            let count = max(0, min(500, Int(vals[1].numberValue ?? 0)))
            return .text(String(repeating: vals[0].displayText, count: count))

        case "split":
            guard vals.count >= 2 else {
                return .list([.text(vals.first?.displayText ?? "")])
            }
            let src = vals[0].displayText
            let sep = vals[1].displayText
            if sep.isEmpty {
                return .list(src.map { .text(String($0)) })
            }
            return .list(src.components(separatedBy: sep).map { .text($0) })

        case "test":
            guard vals.count >= 2 else { return .boolean(false) }
            let hay = vals[0].displayText
            let pat = vals[1].displayText
            guard let regex = try? NSRegularExpression(pattern: pat) else { return .boolean(false) }
            let range = NSRange(hay.startIndex..<hay.endIndex, in: hay)
            return .boolean(regex.firstMatch(in: hay, range: range) != nil)

        case "at":
            guard vals.count >= 2, case .list(let arr) = vals[0], !arr.isEmpty else { return .null }
            let rawIdx = Int(vals[1].numberValue ?? 0)
            let resolved = rawIdx < 0 ? arr.count + rawIdx : rawIdx
            guard arr.indices.contains(resolved) else { return .null }
            return arr[resolved]

        case "first":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return arr.first ?? .null
            }
            return vals.first ?? .null

        case "last":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return arr.last ?? .null
            }
            return vals.last ?? .null

        case "reverse":
            if let firstVal = vals.first, case .list(let arr) = firstVal {
                return .list(Array(arr.reversed()))
            }
            return .text(String((vals.first?.displayText ?? "").reversed()))

        case "unique":
            guard let firstVal = vals.first, case .list(let arr) = firstVal else { return .list([]) }
            var seen = Set<FormulaResultValue>()
            return .list(arr.filter { seen.insert($0).inserted })

        case "includes":
            guard vals.count >= 2, case .list(let arr) = vals[0] else { return .boolean(false) }
            return .boolean(arr.contains { valuesEqual($0, vals[1]) })

        // Dates
        case "now":
            return .date(now)

        case "today":
            return .date(Calendar.current.startOfDay(for: now))

        case "parsedate":
            guard let first = vals.first, let d = first.dateValue else { return .null }
            return .date(d)

        case "dateadd", "datesubtract":
            guard vals.count >= 3, let baseDate = vals[0].dateValue else { return .null }
            let rawAmount = Int(vals[1].numberValue ?? 0)
            let amount = (fn == "datesubtract") ? -rawAmount : rawAmount
            let unit = vals[2].displayText.lowercased()
            let cal = Calendar.current
            let comp: Calendar.Component
            var multiplier = 1
            switch unit {
            case "year", "years": comp = .year
            case "quarter", "quarters": comp = .month; multiplier = 3
            case "month", "months": comp = .month
            case "week", "weeks": comp = .day; multiplier = 7
            case "hour", "hours": comp = .hour
            case "minute", "minutes": comp = .minute
            default: comp = .day
            }
            if let shifted = cal.date(byAdding: comp, value: amount * multiplier, to: baseDate) {
                return .date(shifted)
            }
            return .date(baseDate)

        case "datebetween":
            guard vals.count >= 3,
                  let d1 = vals[0].dateValue,
                  let d2 = vals[1].dateValue else {
                return .number(0)
            }
            let unit = vals[2].displayText.lowercased()
            let cal = Calendar.current
            switch unit {
            case "year", "years":
                return .number(Double(cal.dateComponents([.year], from: d2, to: d1).year ?? 0))
            case "month", "months":
                return .number(Double(cal.dateComponents([.month], from: d2, to: d1).month ?? 0))
            case "week", "weeks":
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: d2), to: cal.startOfDay(for: d1)).day ?? 0
                return .number(Double(days / 7))
            case "hour", "hours":
                return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 3600.0))
            case "minute", "minutes":
                return .number(Foundation.trunc((d1.timeIntervalSince1970 - d2.timeIntervalSince1970) / 60.0))
            default:
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: d2), to: cal.startOfDay(for: d1)).day ?? 0
                return .number(Double(days))
            }

        case "formatdate":
            guard let d = vals.first?.dateValue else { return .text("") }
            let pattern = vals.count >= 2 ? vals[1].displayText : "YYYY-MM-DD"
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = pattern
                .replacingOccurrences(of: "YYYY", with: "yyyy")
                .replacingOccurrences(of: "DD", with: "dd")
            return .text(df.string(from: d))

        case "year":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.year, from: d)))

        case "month":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.month, from: d)))

        case "day", "date":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Double(Calendar.current.component(.day, from: d)))

        case "timestamp":
            guard let d = vals.first?.dateValue else { return .number(0) }
            return .number(Foundation.floor(d.timeIntervalSince1970 * 1000.0))

        case "fromtimestamp":
            guard let ms = vals.first?.numberValue else { return .null }
            return .date(Date(timeIntervalSince1970: ms / 1000.0))

        default:
            return .error("Unknown function '\(rawName)'")
        }
    }

    private static func flattenNumbers(_ values: [FormulaResultValue]) -> [Double] {
        var out: [Double] = []
        for v in values {
            if case .list(let arr) = v {
                out.append(contentsOf: flattenNumbers(arr))
            } else if let n = v.numberValue {
                out.append(n)
            }
        }
        return out
    }

    public static func parseFlexibleDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        if let parsed = iso.date(from: trimmed) {
            return parsed
        }

        let patterns = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy-MM-dd HH:mm", "MMM d, yyyy"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for pat in patterns {
            df.dateFormat = pat
            if let parsed = df.date(from: trimmed) {
                return parsed
            }
        }
        return nil
    }
}

