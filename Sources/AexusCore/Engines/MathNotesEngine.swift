import Foundation

/// Evaluation result for a single line or expression in Math Notes.
public struct MathEvaluation: Equatable, Sendable {
    public var input: String
    public var formattedResult: String
    public var numericValue: Double?
    public var unitLabel: String?
    public var assignedVariable: String?

    public init(
        input: String,
        formattedResult: String,
        numericValue: Double? = nil,
        unitLabel: String? = nil,
        assignedVariable: String? = nil
    ) {
        self.input = input
        self.formattedResult = formattedResult
        self.numericValue = numericValue
        self.unitLabel = unitLabel
        self.assignedVariable = assignedVariable
    }
}

/// Line-indexed evaluation result across a multi-line note.
public struct MathLineEvaluation: Equatable, Sendable {
    public var lineIndex: Int
    public var lineText: String
    public var evaluation: MathEvaluation?
}

/// Recursive-descent math evaluator supporting variables, percentages, functions, and unit conversions.
public final class MathNotesEngine: Sendable {
    private static let shared = MathNotesEngine()

    public init() {}

    /// Quick heuristic check to mark `Note.hasMath`.
    public static func containsMathExpression(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("=") else { return false }
        return shared.evaluate(trimmed) != nil
    }

    /// Evaluates a single line or expression given optional existing variable bindings.
    public func evaluate(_ input: String, variables: [String: Double] = [:]) -> MathEvaluation? {
        var mutableVars = variables
        return evaluateLine(input, variables: &mutableVars, allowBareExpression: true)
    }

    /// Evaluates multiple lines sequentially so variables defined earlier feed subsequent calculations.
    public func evaluateLines(_ lines: [String]) -> [MathLineEvaluation] {
        var variables: [String: Double] = [:]
        var results: [MathLineEvaluation] = []
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasExplicitEquals = trimmed.hasSuffix("=")
            let eval = evaluateLine(line, variables: &variables, allowBareExpression: hasExplicitEquals)
            results.append(MathLineEvaluation(lineIndex: index, lineText: line, evaluation: eval))
        }
        return results
    }

    private func evaluateLine(
        _ rawLine: String,
        variables: inout [String: Double],
        allowBareExpression: Bool
    ) -> MathEvaluation? {
        var working = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        let hasTrailingEquals = working.hasSuffix("=")
        if hasTrailingEquals {
            working.removeLast()
            working = working.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !working.isEmpty else { return nil }

        // Check variable assignment: `identifier = expression`
        var assignedVariable: String?
        if let eqIndex = findAssignmentEquals(in: working) {
            let lhs = working[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let rhs = working[working.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidVariableName(lhs), !rhs.isEmpty else { return nil }
            assignedVariable = lhs
            working = rhs
        } else if !hasTrailingEquals && !allowBareExpression {
            return nil
        }

        // Try unit conversion first (e.g. `10 km to mi` or `100 f to c`)
        if let unitEval = evaluateUnitConversion(working, variables: variables, input: rawLine) {
            if let assignedVariable, let value = unitEval.numericValue {
                variables[assignedVariable] = value
            }
            var result = unitEval
            result.assignedVariable = assignedVariable
            // Pure variable assignments without trailing `=` shouldn't emit inline answer unless asked,
            // wait: returning evaluation with assignedVariable lets caller check `hasTrailingEquals` or inspect value.
            if assignedVariable != nil && !hasTrailingEquals && !allowBareExpression {
                return nil
            }
            return result
        }

        // Evaluate mathematical expression
        do {
            let value = try evaluateExpression(working, variables: variables)
            guard value.isFinite else { return nil }
            if let assignedVariable {
                variables[assignedVariable] = value
            }
            if assignedVariable != nil && !hasTrailingEquals {
                return MathEvaluation(
                    input: rawLine,
                    formattedResult: Self.formatNumber(value, maxDecimals: 6),
                    numericValue: value,
                    assignedVariable: assignedVariable
                )
            }
            return MathEvaluation(
                input: rawLine,
                formattedResult: Self.formatNumber(value, maxDecimals: 6),
                numericValue: value,
                assignedVariable: assignedVariable
            )
        } catch {
            return nil
        }
    }

    // MARK: - Unit Conversions

    private enum UnitCategory {
        case length
        case mass
        case temperature
        case data
        case time
        case volume
    }

    private struct UnitDefinition {
        let category: UnitCategory
        let displaySymbol: String
        let factorToBase: Double
    }

    private static let unitTable: [String: UnitDefinition] = [
        // Length (base: meter)
        "mm": UnitDefinition(category: .length, displaySymbol: "mm", factorToBase: 0.001),
        "millimeter": UnitDefinition(category: .length, displaySymbol: "mm", factorToBase: 0.001),
        "millimeters": UnitDefinition(category: .length, displaySymbol: "mm", factorToBase: 0.001),
        "cm": UnitDefinition(category: .length, displaySymbol: "cm", factorToBase: 0.01),
        "centimeter": UnitDefinition(category: .length, displaySymbol: "cm", factorToBase: 0.01),
        "centimeters": UnitDefinition(category: .length, displaySymbol: "cm", factorToBase: 0.01),
        "m": UnitDefinition(category: .length, displaySymbol: "m", factorToBase: 1.0),
        "meter": UnitDefinition(category: .length, displaySymbol: "m", factorToBase: 1.0),
        "meters": UnitDefinition(category: .length, displaySymbol: "m", factorToBase: 1.0),
        "km": UnitDefinition(category: .length, displaySymbol: "km", factorToBase: 1000.0),
        "kilometer": UnitDefinition(category: .length, displaySymbol: "km", factorToBase: 1000.0),
        "kilometers": UnitDefinition(category: .length, displaySymbol: "km", factorToBase: 1000.0),
        "in": UnitDefinition(category: .length, displaySymbol: "in", factorToBase: 0.0254),
        "inch": UnitDefinition(category: .length, displaySymbol: "in", factorToBase: 0.0254),
        "inches": UnitDefinition(category: .length, displaySymbol: "in", factorToBase: 0.0254),
        "ft": UnitDefinition(category: .length, displaySymbol: "ft", factorToBase: 0.3048),
        "foot": UnitDefinition(category: .length, displaySymbol: "ft", factorToBase: 0.3048),
        "feet": UnitDefinition(category: .length, displaySymbol: "ft", factorToBase: 0.3048),
        "yd": UnitDefinition(category: .length, displaySymbol: "yd", factorToBase: 0.9144),
        "yard": UnitDefinition(category: .length, displaySymbol: "yd", factorToBase: 0.9144),
        "yards": UnitDefinition(category: .length, displaySymbol: "yd", factorToBase: 0.9144),
        "mi": UnitDefinition(category: .length, displaySymbol: "mi", factorToBase: 1609.344),
        "mile": UnitDefinition(category: .length, displaySymbol: "mi", factorToBase: 1609.344),
        "miles": UnitDefinition(category: .length, displaySymbol: "mi", factorToBase: 1609.344),

        // Mass (base: kilogram)
        "mg": UnitDefinition(category: .mass, displaySymbol: "mg", factorToBase: 0.000001),
        "g": UnitDefinition(category: .mass, displaySymbol: "g", factorToBase: 0.001),
        "gram": UnitDefinition(category: .mass, displaySymbol: "g", factorToBase: 0.001),
        "grams": UnitDefinition(category: .mass, displaySymbol: "g", factorToBase: 0.001),
        "kg": UnitDefinition(category: .mass, displaySymbol: "kg", factorToBase: 1.0),
        "kilogram": UnitDefinition(category: .mass, displaySymbol: "kg", factorToBase: 1.0),
        "kilograms": UnitDefinition(category: .mass, displaySymbol: "kg", factorToBase: 1.0),
        "oz": UnitDefinition(category: .mass, displaySymbol: "oz", factorToBase: 0.028349523125),
        "lb": UnitDefinition(category: .mass, displaySymbol: "lb", factorToBase: 0.45359237),
        "lbs": UnitDefinition(category: .mass, displaySymbol: "lb", factorToBase: 0.45359237),
        "pound": UnitDefinition(category: .mass, displaySymbol: "lb", factorToBase: 0.45359237),
        "pounds": UnitDefinition(category: .mass, displaySymbol: "lb", factorToBase: 0.45359237),

        // Temperature (special handling)
        "c": UnitDefinition(category: .temperature, displaySymbol: "°C", factorToBase: 1),
        "°c": UnitDefinition(category: .temperature, displaySymbol: "°C", factorToBase: 1),
        "celsius": UnitDefinition(category: .temperature, displaySymbol: "°C", factorToBase: 1),
        "f": UnitDefinition(category: .temperature, displaySymbol: "°F", factorToBase: 1),
        "°f": UnitDefinition(category: .temperature, displaySymbol: "°F", factorToBase: 1),
        "fahrenheit": UnitDefinition(category: .temperature, displaySymbol: "°F", factorToBase: 1),
        "k": UnitDefinition(category: .temperature, displaySymbol: "K", factorToBase: 1),
        "kelvin": UnitDefinition(category: .temperature, displaySymbol: "K", factorToBase: 1),

        // Data (base: byte, binary 1024)
        "b": UnitDefinition(category: .data, displaySymbol: "B", factorToBase: 1),
        "byte": UnitDefinition(category: .data, displaySymbol: "B", factorToBase: 1),
        "bytes": UnitDefinition(category: .data, displaySymbol: "B", factorToBase: 1),
        "kb": UnitDefinition(category: .data, displaySymbol: "KB", factorToBase: 1024),
        "mb": UnitDefinition(category: .data, displaySymbol: "MB", factorToBase: 1024 * 1024),
        "gb": UnitDefinition(category: .data, displaySymbol: "GB", factorToBase: 1024 * 1024 * 1024),
        "tb": UnitDefinition(category: .data, displaySymbol: "TB", factorToBase: 1024 * 1024 * 1024 * 1024),

        // Time (base: second)
        "ms": UnitDefinition(category: .time, displaySymbol: "ms", factorToBase: 0.001),
        "s": UnitDefinition(category: .time, displaySymbol: "sec", factorToBase: 1),
        "sec": UnitDefinition(category: .time, displaySymbol: "sec", factorToBase: 1),
        "secs": UnitDefinition(category: .time, displaySymbol: "sec", factorToBase: 1),
        "second": UnitDefinition(category: .time, displaySymbol: "sec", factorToBase: 1),
        "seconds": UnitDefinition(category: .time, displaySymbol: "sec", factorToBase: 1),
        "min": UnitDefinition(category: .time, displaySymbol: "min", factorToBase: 60),
        "mins": UnitDefinition(category: .time, displaySymbol: "min", factorToBase: 60),
        "minute": UnitDefinition(category: .time, displaySymbol: "min", factorToBase: 60),
        "minutes": UnitDefinition(category: .time, displaySymbol: "min", factorToBase: 60),
        "h": UnitDefinition(category: .time, displaySymbol: "hr", factorToBase: 3600),
        "hr": UnitDefinition(category: .time, displaySymbol: "hr", factorToBase: 3600),
        "hrs": UnitDefinition(category: .time, displaySymbol: "hr", factorToBase: 3600),
        "hour": UnitDefinition(category: .time, displaySymbol: "hr", factorToBase: 3600),
        "hours": UnitDefinition(category: .time, displaySymbol: "hr", factorToBase: 3600),
        "d": UnitDefinition(category: .time, displaySymbol: "day", factorToBase: 86400),
        "day": UnitDefinition(category: .time, displaySymbol: "day", factorToBase: 86400),
        "days": UnitDefinition(category: .time, displaySymbol: "day", factorToBase: 86400),

        // Volume (base: liter)
        "ml": UnitDefinition(category: .volume, displaySymbol: "mL", factorToBase: 0.001),
        "l": UnitDefinition(category: .volume, displaySymbol: "L", factorToBase: 1.0),
        "liter": UnitDefinition(category: .volume, displaySymbol: "L", factorToBase: 1.0),
        "liters": UnitDefinition(category: .volume, displaySymbol: "L", factorToBase: 1.0),
        "gal": UnitDefinition(category: .volume, displaySymbol: "gal", factorToBase: 3.785411784),
        "gallon": UnitDefinition(category: .volume, displaySymbol: "gal", factorToBase: 3.785411784),
        "gallons": UnitDefinition(category: .volume, displaySymbol: "gal", factorToBase: 3.785411784),
        "cup": UnitDefinition(category: .volume, displaySymbol: "cup", factorToBase: 0.2365882365),
        "cups": UnitDefinition(category: .volume, displaySymbol: "cup", factorToBase: 0.2365882365)
    ]

    private static let unitConversionRegex = try? NSRegularExpression(
        pattern: #"^(.+?)\s*([a-zA-Z°]+)\s+(?:to|in)\s+([a-zA-Z°]+)$"#,
        options: [.caseInsensitive]
    )

    private func evaluateUnitConversion(
        _ expression: String,
        variables: [String: Double],
        input: String
    ) -> MathEvaluation? {
        guard let regex = Self.unitConversionRegex else { return nil }
        let nsText = expression as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: expression, options: [], range: range),
              match.numberOfRanges == 4 else {
            return nil
        }
        let amountText = nsText.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
        let fromKey = nsText.substring(with: match.range(at: 2)).lowercased()
        let toKey = nsText.substring(with: match.range(at: 3)).lowercased()

        guard !amountText.isEmpty,
              let fromUnit = Self.unitTable[fromKey],
              let toUnit = Self.unitTable[toKey],
              fromUnit.category == toUnit.category,
              let amount = try? evaluateExpression(amountText, variables: variables) else {
            return nil
        }

        let converted: Double
        if fromUnit.category == .temperature {
            converted = Self.convertTemperature(amount, from: fromUnit.displaySymbol, to: toUnit.displaySymbol)
        } else {
            let base = amount * fromUnit.factorToBase
            converted = base / toUnit.factorToBase
        }

        let formattedNumber = Self.formatNumber(converted, maxDecimals: abs(converted) < 0.01 && converted != 0 ? 4 : 2)
        return MathEvaluation(
            input: input,
            formattedResult: "\(formattedNumber) \(toUnit.displaySymbol)",
            numericValue: converted,
            unitLabel: toUnit.displaySymbol
        )
    }

    private static func convertTemperature(_ value: Double, from: String, to: String) -> Double {
        let celsius: Double
        switch from {
        case "°C": celsius = value
        case "°F": celsius = (value - 32.0) * 5.0 / 9.0
        case "K": celsius = value - 273.15
        default: celsius = value
        }
        switch to {
        case "°C": return celsius
        case "°F": return celsius * 9.0 / 5.0 + 32.0
        case "K": return celsius + 273.15
        default: return celsius
        }
    }

    // MARK: - Expression Tokenizer & Recursive-Descent Parser

    private enum Token: Equatable, Sendable {
        case number(Double)
        case identifier(String)
        case plus
        case minus
        case multiply
        case divide
        case percent
        case caret
        case leftParen
        case rightParen
        case comma
        case ofKeyword
    }

    private static let tokenMemo = AexusTextMemo<[Token]>(
        maxCount: 256, maxCostBytes: 2 * 1024 * 1024
    )

    private enum ParseError: Error {
        case syntaxError
        case unknownIdentifier(String)
        case divisionByZero
    }

    private struct EvalValue {
        var number: Double
        var isPercentage: Bool
    }

    private func evaluateExpression(_ text: String, variables: [String: Double]) throws -> Double {
        let tokens = try tokenize(text)
        guard !tokens.isEmpty else { throw ParseError.syntaxError }
        var parser = Parser(tokens: tokens, variables: variables)
        let result = try parser.parseAdditive()
        guard parser.isAtEnd else { throw ParseError.syntaxError }
        return result.number
    }

    private func tokenize(_ text: String) throws -> [Token] {
        try Self.tokenMemo.value(for: text, costEstimator: { tokens in
            var cost = tokens.count * MemoryLayout<Token>.stride
            for case .identifier(let identifier) in tokens {
                cost += identifier.utf8.count
            }
            return cost
        }) {
            try tokenizeUncached(text)
        }
    }

    private func tokenizeUncached(_ text: String) throws -> [Token] {
        var tokens: [Token] = []
        var parenIsFunctionCall: [Bool] = []
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if ch.isWhitespace {
                i += 1
                continue
            }

            if ch.isNumber || (ch == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var numStr = ""
                var seenDot = false
                let inFunctionArgList = parenIsFunctionCall.last == true
                while i < chars.count {
                    let c = chars[i]
                    if c.isNumber {
                        numStr.append(c)
                        i += 1
                    } else if c == "." && !seenDot {
                        seenDot = true
                        numStr.append(c)
                        i += 1
                    } else if c == "," && !inFunctionArgList && isThousandsSeparator(chars: chars, commaIndex: i) {
                        i += 1
                    } else {
                        break
                    }
                }
                guard let val = Double(numStr) else { throw ParseError.syntaxError }
                tokens.append(.number(val))
                continue
            }

            if ch.isLetter || ch == "_" || ch == "π" {
                var ident = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "π" {
                    ident.append(chars[i])
                    i += 1
                }
                if ident.lowercased() == "of" {
                    tokens.append(.ofKeyword)
                } else {
                    tokens.append(.identifier(ident))
                }
                continue
            }

            switch ch {
            case "+": tokens.append(.plus)
            case "-", "−": tokens.append(.minus)
            case "*", "×": tokens.append(.multiply)
            case "/", "÷": tokens.append(.divide)
            case "%": tokens.append(.percent)
            case "^": tokens.append(.caret)
            case "(":
                if case .identifier = tokens.last {
                    parenIsFunctionCall.append(true)
                } else {
                    parenIsFunctionCall.append(false)
                }
                tokens.append(.leftParen)
            case ")":
                _ = parenIsFunctionCall.popLast()
                tokens.append(.rightParen)
            case ",": tokens.append(.comma)
            default:
                throw ParseError.syntaxError
            }
            i += 1
        }
        return tokens
    }

    private func isThousandsSeparator(chars: [Character], commaIndex: Int) -> Bool {
        guard commaIndex > 0, commaIndex + 3 < chars.count else { return false }
        let afterThreeIsNotDigit = (commaIndex + 4 >= chars.count) || !chars[commaIndex + 4].isNumber
        return chars[commaIndex - 1].isNumber
            && chars[commaIndex + 1].isNumber
            && chars[commaIndex + 2].isNumber
            && chars[commaIndex + 3].isNumber
            && afterThreeIsNotDigit
    }

    private struct Parser {
        let tokens: [Token]
        let variables: [String: Double]
        var index: Int = 0

        var isAtEnd: Bool { index >= tokens.count }
        var current: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func advance() -> Token? {
            guard index < tokens.count else { return nil }
            let tok = tokens[index]
            index += 1
            return tok
        }

        // Additive: handles `200 + 15%` -> 230 and `200 - 15%` -> 170
        mutating func parseAdditive() throws -> EvalValue {
            var left = try parseMultiplicative()
            while let tok = current {
                switch tok {
                case .plus:
                    _ = advance()
                    let right = try parseMultiplicative()
                    if right.isPercentage && !left.isPercentage {
                        left = EvalValue(number: left.number * (1.0 + right.number), isPercentage: false)
                    } else {
                        left = EvalValue(number: left.number + right.number, isPercentage: left.isPercentage && right.isPercentage)
                    }
                case .minus:
                    _ = advance()
                    let right = try parseMultiplicative()
                    if right.isPercentage && !left.isPercentage {
                        left = EvalValue(number: left.number * (1.0 - right.number), isPercentage: false)
                    } else {
                        left = EvalValue(number: left.number - right.number, isPercentage: left.isPercentage && right.isPercentage)
                    }
                default:
                    return left
                }
            }
            return left
        }

        mutating func parseMultiplicative() throws -> EvalValue {
            var left = try parsePower()
            while let tok = current {
                switch tok {
                case .multiply, .ofKeyword:
                    _ = advance()
                    let right = try parsePower()
                    left = EvalValue(number: left.number * right.number, isPercentage: false)
                case .divide:
                    _ = advance()
                    let right = try parsePower()
                    guard right.number != 0 else { throw ParseError.divisionByZero }
                    left = EvalValue(number: left.number / right.number, isPercentage: false)
                case .percent:
                    // Modulo operator ONLY if followed by a primary expression start (not EOF, +, -, *, /, ), comma, of)
                    if isModuloContext(nextIndex: index + 1) {
                        _ = advance()
                        let right = try parsePower()
                        guard right.number != 0 else { throw ParseError.divisionByZero }
                        left = EvalValue(number: left.number.truncatingRemainder(dividingBy: right.number), isPercentage: false)
                    } else {
                        return left
                    }
                case .leftParen, .identifier:
                    // Implicit multiplication e.g. `2(3+4)` or `2pi`
                    let right = try parsePower()
                    left = EvalValue(number: left.number * right.number, isPercentage: false)
                default:
                    return left
                }
            }
            return left
        }

        private func isModuloContext(nextIndex: Int) -> Bool {
            guard nextIndex < tokens.count else { return false }
            switch tokens[nextIndex] {
            case .number, .identifier, .leftParen, .plus, .minus:
                return true
            default:
                return false
            }
        }

        mutating func parsePower() throws -> EvalValue {
            let base = try parseUnary()
            if current == .caret {
                _ = advance()
                let exponent = try parsePower()
                return EvalValue(number: pow(base.number, exponent.number), isPercentage: false)
            }
            return base
        }

        mutating func parseUnary() throws -> EvalValue {
            if current == .plus {
                _ = advance()
                return try parseUnary()
            }
            if current == .minus {
                _ = advance()
                let val = try parseUnary()
                return EvalValue(number: -val.number, isPercentage: val.isPercentage)
            }
            return try parsePostfix()
        }

        mutating func parsePostfix() throws -> EvalValue {
            var val = try parsePrimary()
            if current == .percent && !isModuloContext(nextIndex: index + 1) {
                _ = advance()
                val = EvalValue(number: val.number / 100.0, isPercentage: true)
            }
            return val
        }

        mutating func parsePrimary() throws -> EvalValue {
            guard let tok = advance() else { throw ParseError.syntaxError }
            switch tok {
            case .number(let n):
                return EvalValue(number: n, isPercentage: false)
            case .leftParen:
                let inner = try parseAdditive()
                guard advance() == .rightParen else { throw ParseError.syntaxError }
                return inner
            case .identifier(let rawName):
                let name = rawName.lowercased()
                if current == .leftParen {
                    _ = advance()
                    var args: [Double] = []
                    if current != .rightParen {
                        args.append(try parseAdditive().number)
                        while current == .comma {
                            _ = advance()
                            args.append(try parseAdditive().number)
                        }
                    }
                    guard advance() == .rightParen else { throw ParseError.syntaxError }
                    return EvalValue(number: try applyFunction(name, args: args), isPercentage: false)
                }
                if let val = variables[rawName] ?? variables[name] {
                    return EvalValue(number: val, isPercentage: false)
                }
                switch name {
                case "pi", "π": return EvalValue(number: Double.pi, isPercentage: false)
                case "e": return EvalValue(number: M_E, isPercentage: false)
                case "tau": return EvalValue(number: 2.0 * Double.pi, isPercentage: false)
                default: throw ParseError.unknownIdentifier(rawName)
                }
            default:
                throw ParseError.syntaxError
            }
        }

        private func applyFunction(_ name: String, args: [Double]) throws -> Double {
            switch name {
            case "sqrt":
                guard args.count == 1, args[0] >= 0 else { throw ParseError.syntaxError }
                return Foundation.sqrt(args[0])
            case "abs":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Swift.abs(args[0])
            case "sin":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.sin(args[0])
            case "cos":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.cos(args[0])
            case "tan":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.tan(args[0])
            case "log":
                guard args.count == 1, args[0] > 0 else { throw ParseError.syntaxError }
                return Foundation.log10(args[0])
            case "ln":
                guard args.count == 1, args[0] > 0 else { throw ParseError.syntaxError }
                return Foundation.log(args[0])
            case "exp":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.exp(args[0])
            case "round":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.round(args[0])
            case "floor":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.floor(args[0])
            case "ceil":
                guard args.count == 1 else { throw ParseError.syntaxError }
                return Foundation.ceil(args[0])
            case "min":
                guard let m = args.min() else { throw ParseError.syntaxError }
                return m
            case "max":
                guard let m = args.max() else { throw ParseError.syntaxError }
                return m
            default:
                throw ParseError.unknownIdentifier(name)
            }
        }
    }

    // MARK: - Helpers

    private func findAssignmentEquals(in text: String) -> String.Index? {
        // Look for first `=` not preceded/followed by another `=`
        guard let eqIdx = text.firstIndex(of: "=") else { return nil }
        return eqIdx
    }

    private static func isValidVariableName(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    public static func formatNumber(_ value: Double, maxDecimals: Int = 6) -> String {
        let roundedToZero = abs(value) < 1e-12 ? 0.0 : value
        if roundedToZero.rounded(.towardZero) == roundedToZero, abs(roundedToZero) < 1e15 {
            return String(Int64(roundedToZero))
        }
        let factor = pow(10.0, Double(maxDecimals))
        let rounded = (roundedToZero * factor).rounded() / factor
        if rounded.rounded(.towardZero) == rounded, abs(rounded) < 1e15 {
            return String(Int64(rounded))
        }
        var formatted = String(format: "%.\(maxDecimals)f", rounded)
        if formatted.contains(".") {
            while formatted.last == "0" {
                formatted.removeLast()
            }
            if formatted.last == "." {
                formatted.removeLast()
            }
        }
        return formatted
    }
}
