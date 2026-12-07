import Foundation
import AppKit
import CoreText
import CoreGraphics
import SwiftUI
import AexusCore

// MARK: - LaTeX AST

public enum LaTeXMathFontStyle: Hashable, Sendable {
    case normal       // Default TeX math (italic letters, upright digits/operators)
    case upright      // \mathrm, \text, \operatorname
    case italic       // \mathit, \textit
    case bold         // \mathbf, \textbf, \boldsymbol
    case boldItalic   // \boldsymbol on letters
    case blackboard   // \mathbb
    case calligraphic // \mathcal
    case monospace    // \mathtt
    case sansSerif    // \mathsf
}

public enum LaTeXAccentKind: String, Hashable, Sendable {
    case hat
    case bar
    case overline
    case underline
    case vec
    case tilde
    case dot
    case ddot
    case overbrace
    case underbrace
}

public enum LaTeXMatrixAlignment: Hashable, Sendable {
    case centered
    case left
    case alignedPairs // right-left alternating for align / aligned / split
}

public indirect enum LaTeXNode: Equatable, Sendable {
    case empty
    case symbol(String, isOperator: Bool, isRelation: Bool, isBigOp: Bool, forceUpright: Bool)
    case text(String, style: LaTeXMathFontStyle)
    case sequence([LaTeXNode])
    case fraction(numerator: LaTeXNode, denominator: LaTeXNode, showBar: Bool)
    case radical(index: LaTeXNode?, radicand: LaTeXNode)
    case script(base: LaTeXNode, superscript: LaTeXNode?, subscriptNode: LaTeXNode?)
    case delimited(left: String, right: String, body: LaTeXNode)
    case accent(kind: LaTeXAccentKind, body: LaTeXNode)
    case matrix(rows: [[LaTeXNode]], leftDelim: String?, rightDelim: String?, alignment: LaTeXMatrixAlignment)
    case styled(style: LaTeXMathFontStyle, body: LaTeXNode)
    case colored(colorName: String, body: LaTeXNode)
    case space(CGFloat) // in em units
}

// MARK: - Recursive-Descent LaTeX Parser

public enum LaTeXParser {
    public static func parse(_ input: String) -> LaTeXNode {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip outer $...$, $$...$$, \(...\), \[...\] if accidentally included
        if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count >= 4 {
            trimmed = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if trimmed.hasPrefix("$") && trimmed.hasSuffix("$") && trimmed.count >= 2 {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if trimmed.hasPrefix(#"\["#) && trimmed.hasSuffix(#"\]"#) && trimmed.count >= 4 {
            trimmed = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if trimmed.hasPrefix(#"\("#) && trimmed.hasSuffix(#"\)"#) && trimmed.count >= 4 {
            trimmed = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var parser = ParserState(source: trimmed)
        return parser.parseSequence(stopTokens: [])
    }

    private struct ParserState {
        let chars: [Character]
        var pos: Int = 0

        init(source: String) {
            self.chars = Array(source)
        }

        var isAtEnd: Bool { pos >= chars.count }

        func peek(_ offset: Int = 0) -> Character? {
            let idx = pos + offset
            return idx < chars.count ? chars[idx] : nil
        }

        mutating func skipSpaces() {
            while let c = peek(), c == " " || c == "\t" || c == "\n" || c == "\r" {
                pos += 1
            }
        }

        mutating func readCommandName() -> String {
            // Assumes current char is '\'
            pos += 1
            guard let first = peek() else { return "" }
            if !first.isLetter {
                pos += 1
                return String(first)
            }
            let start = pos
            while let c = peek(), c.isLetter {
                pos += 1
            }
            // Optional trailing * (e.g. \operatorname*, \begin{align*})
            if peek() == "*" {
                pos += 1
            }
            return String(chars[start..<pos])
        }

        mutating func readBracedRawText() -> String {
            skipSpaces()
            guard peek() == "{" else {
                if let c = peek() {
                    pos += 1
                    return String(c)
                }
                return ""
            }
            pos += 1 // consume '{'
            var depth = 1
            var out = ""
            while !isAtEnd && depth > 0 {
                let c = chars[pos]
                pos += 1
                if c == "\\" && !isAtEnd {
                    let next = chars[pos]
                    if next == "{" || next == "}" || next == "%" || next == "$" || next == "_" || next == "&" || next == "#" {
                        out.append(next)
                        pos += 1
                        continue
                    }
                    out.append(c)
                } else if c == "{" {
                    depth += 1
                    out.append(c)
                } else if c == "}" {
                    depth -= 1
                    if depth > 0 { out.append(c) }
                } else {
                    out.append(c)
                }
            }
            return out
        }

        mutating func readOptionalBracketNode() -> LaTeXNode? {
            skipSpaces()
            guard peek() == "[" else { return nil }
            pos += 1
            let node = parseSequence(stopTokens: ["]"])
            if peek() == "]" { pos += 1 }
            return node
        }

        mutating func parseSequence(stopTokens: Set<String>) -> LaTeXNode {
            var items: [LaTeXNode] = []
            while !isAtEnd {
                skipSpaces()
                guard !isAtEnd else { break }

                if let c = peek() {
                    if stopTokens.contains(String(c)) {
                        break
                    }
                    if c == "\\" {
                        if stopTokens.contains("\\\\") && peek(1) == "\\" {
                            break
                        }
                        if stopTokens.contains("\\right") && matchesKeyword("\\right") {
                            break
                        }
                        if stopTokens.contains("\\end") && matchesKeyword("\\end") {
                            break
                        }
                    }
                }

                // Handle \over infix fraction (e.g., {a \over b})
                if matchesKeyword("\\over") {
                    pos += 5
                    let rhs = parseSequence(stopTokens: stopTokens)
                    let lhs: LaTeXNode = items.count == 1 ? items[0] : .sequence(items)
                    return .fraction(numerator: lhs, denominator: rhs, showBar: true)
                }
                if matchesKeyword("\\choose") {
                    pos += 7
                    let rhs = parseSequence(stopTokens: stopTokens)
                    let lhs: LaTeXNode = items.count == 1 ? items[0] : .sequence(items)
                    return .delimited(left: "(", right: ")", body: .fraction(numerator: lhs, denominator: rhs, showBar: false))
                }

                let startPos = pos
                if let atom = parseAtomWithScripts() {
                    items.append(atom)
                } else if pos == startPos {
                    // Safety guarantee against infinite loops on unexpected tokens
                    pos += 1
                }
            }

            if items.isEmpty { return .empty }
            if items.count == 1 { return items[0] }
            return .sequence(items)
        }

        func matchesKeyword(_ keyword: String) -> Bool {
            let kChars = Array(keyword)
            guard pos + kChars.count <= chars.count else { return false }
            for i in 0..<kChars.count {
                if chars[pos + i] != kChars[i] { return false }
            }
            if pos + kChars.count < chars.count {
                let after = chars[pos + kChars.count]
                if after.isLetter { return false }
            }
            return true
        }

        mutating func parseAtomWithScripts() -> LaTeXNode? {
            guard let base = parseAtom() else { return nil }
            var sup: LaTeXNode?
            var sub: LaTeXNode?

            while true {
                skipSpaces()
                if peek() == "^" {
                    pos += 1
                    let arg = parseRequiredArgument()
                    if let existing = sup {
                        sup = .sequence([existing, arg])
                    } else {
                        sup = arg
                    }
                } else if peek() == "_" {
                    pos += 1
                    let arg = parseRequiredArgument()
                    if let existing = sub {
                        sub = .sequence([existing, arg])
                    } else {
                        sub = arg
                    }
                } else if peek() == "'" {
                    var primeText = ""
                    while peek() == "'" {
                        primeText.append("′")
                        pos += 1
                    }
                    let primeNode = LaTeXNode.symbol(primeText, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
                    if let existing = sup {
                        sup = .sequence([existing, primeNode])
                    } else {
                        sup = primeNode
                    }
                } else {
                    break
                }
            }

            if sup != nil || sub != nil {
                return .script(base: base, superscript: sup, subscriptNode: sub)
            }
            return base
        }

        mutating func parseRequiredArgument() -> LaTeXNode {
            skipSpaces()
            guard !isAtEnd else { return .empty }
            if peek() == "{" {
                pos += 1
                let inner = parseSequence(stopTokens: ["}"])
                if peek() == "}" { pos += 1 }
                return inner
            }
            return parseAtom() ?? .empty
        }

        mutating func parseAtom() -> LaTeXNode? {
            skipSpaces()
            guard let c = peek() else { return nil }

            // Braced group
            if c == "{" {
                pos += 1
                let inner = parseSequence(stopTokens: ["}"])
                if peek() == "}" { pos += 1 }
                return inner
            }

            if c == "}" {
                pos += 1
                return nil
            }

            // Command
            if c == "\\" {
                return parseCommand()
            }

            // Explicit spacing character `~`
            if c == "~" {
                pos += 1
                return .space(0.32)
            }

            // Multi-digit numbers stay grouped as upright text
            if c.isNumber {
                let start = pos
                while let ch = peek(), ch.isNumber || (ch == "." && (peek(1)?.isNumber ?? false)) {
                    pos += 1
                }
                return .symbol(String(chars[start..<pos]), isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
            }

            // Operators, relations, punctuation, variables
            pos += 1
            switch c {
            case "+":
                return .symbol("+", isOperator: true, isRelation: false, isBigOp: false, forceUpright: true)
            case "-":
                return .symbol("−", isOperator: true, isRelation: false, isBigOp: false, forceUpright: true)
            case "=":
                return .symbol("=", isOperator: false, isRelation: true, isBigOp: false, forceUpright: true)
            case "<", ">":
                return .symbol(String(c), isOperator: false, isRelation: true, isBigOp: false, forceUpright: true)
            case ",":
                return .sequence([.symbol(",", isOperator: false, isRelation: false, isBigOp: false, forceUpright: true), .space(0.16)])
            case ";":
                return .sequence([.symbol(";", isOperator: false, isRelation: false, isBigOp: false, forceUpright: true), .space(0.18)])
            case ":":
                return .symbol(":", isOperator: false, isRelation: true, isBigOp: false, forceUpright: true)
            case "(", ")", "[", "]", "|", "/", "!", "?", ".":
                return .symbol(String(c), isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
            default:
                return .symbol(String(c), isOperator: false, isRelation: false, isBigOp: false, forceUpright: !c.isLetter)
            }
        }

        mutating func parseDelimiterToken() -> String {
            skipSpaces()
            guard let c = peek() else { return "." }
            if c == "\\" {
                let cmd = readCommandName()
                switch cmd {
                case "{", "lbrace": return "{"
                case "}", "rbrace": return "}"
                case "|", "Vert", "lVert", "rVert": return "‖"
                case "vert", "lvert", "rvert": return "|"
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                case "backslash": return "\\"
                default: return "."
                }
            }
            pos += 1
            return String(c)
        }

        mutating func parseCommand() -> LaTeXNode? {
            let cmd = readCommandName()
            guard !cmd.isEmpty else { return nil }

            switch cmd {
            // Fractions & Binomials
            case "frac", "dfrac", "tfrac", "cfrac":
                let num = parseRequiredArgument()
                let den = parseRequiredArgument()
                return .fraction(numerator: num, denominator: den, showBar: true)
            case "binom", "dbinom", "tbinom":
                let num = parseRequiredArgument()
                let den = parseRequiredArgument()
                return .delimited(left: "(", right: ")", body: .fraction(numerator: num, denominator: den, showBar: false))

            // Roots
            case "sqrt":
                let idx = readOptionalBracketNode()
                let rad = parseRequiredArgument()
                return .radical(index: idx, radicand: rad)

            // Scalable Delimiters
            case "left":
                let leftDelim = parseDelimiterToken()
                let body = parseSequence(stopTokens: ["\\right"])
                var rightDelim = "."
                if matchesKeyword("\\right") {
                    pos += 6
                    rightDelim = parseDelimiterToken()
                }
                return .delimited(left: leftDelim, right: rightDelim, body: body)
            case "right":
                _ = parseDelimiterToken()
                return .empty
            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "middle":
                let d = parseDelimiterToken()
                return d == "." ? .empty : .symbol(d, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)

            // Environments (matrix, pmatrix, bmatrix, cases, aligned, align, gather, split, array)
            case "begin":
                let envName = readBracedRawText().trimmingCharacters(in: .whitespacesAndNewlines)
                if envName == "array" {
                    _ = readBracedRawText() // consume column alignment spec like {cc}
                }
                return parseEnvironment(name: envName)
            case "end":
                _ = readBracedRawText()
                return .empty

            // Accents & Over/Under
            case "hat", "widehat":
                return .accent(kind: .hat, body: parseRequiredArgument())
            case "bar":
                return .accent(kind: .bar, body: parseRequiredArgument())
            case "overline":
                return .accent(kind: .overline, body: parseRequiredArgument())
            case "underline":
                return .accent(kind: .underline, body: parseRequiredArgument())
            case "vec", "overrightarrow":
                return .accent(kind: .vec, body: parseRequiredArgument())
            case "tilde", "widetilde":
                return .accent(kind: .tilde, body: parseRequiredArgument())
            case "dot":
                return .accent(kind: .dot, body: parseRequiredArgument())
            case "ddot":
                return .accent(kind: .ddot, body: parseRequiredArgument())
            case "overbrace":
                return .accent(kind: .overbrace, body: parseRequiredArgument())
            case "underbrace":
                return .accent(kind: .underbrace, body: parseRequiredArgument())

            // Font Styles & Text
            case "text", "textrm", "mbox", "hbox":
                return .text(readBracedRawText(), style: .upright)
            case "textbf":
                return .text(readBracedRawText(), style: .bold)
            case "textit":
                return .text(readBracedRawText(), style: .italic)
            case "texttt":
                return .text(readBracedRawText(), style: .monospace)
            case "mathrm", "operatorname", "operatorname*":
                return .styled(style: .upright, body: parseRequiredArgument())
            case "mathit":
                return .styled(style: .italic, body: parseRequiredArgument())
            case "mathbf", "bf":
                return .styled(style: .bold, body: parseRequiredArgument())
            case "boldsymbol", "bm":
                return .styled(style: .boldItalic, body: parseRequiredArgument())
            case "mathbb":
                return .styled(style: .blackboard, body: parseRequiredArgument())
            case "mathcal", "mathscr":
                return .styled(style: .calligraphic, body: parseRequiredArgument())
            case "mathsf":
                return .styled(style: .sansSerif, body: parseRequiredArgument())
            case "mathtt":
                return .styled(style: .monospace, body: parseRequiredArgument())
            case "textcolor":
                let color = readBracedRawText()
                let body = parseRequiredArgument()
                return .colored(colorName: color, body: body)
            case "color":
                let color = readBracedRawText()
                let rest = parseSequence(stopTokens: ["}"])
                return .colored(colorName: color, body: rest)

            // Spacing
            case ",": return .space(0.17)
            case ":": return .space(0.22)
            case ";": return .space(0.28)
            case "!": return .space(-0.14)
            case " ": return .space(0.30)
            case "quad": return .space(0.85)
            case "qquad": return .space(1.65)
            case "enspace": return .space(0.50)
            case "thinspace": return .space(0.17)
            case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "limits", "nolimits", "notag", "nonumber":
                return .empty

            // Escaped literal symbols
            case "{", "}", "%", "$", "#", "_", "&":
                return .symbol(cmd, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
            case "\\":
                return .space(0.40)

            // Named upright math functions
            case _ where Self.uprightFunctions.contains(cmd):
                return .symbol(cmd, isOperator: false, isRelation: false, isBigOp: Self.limitFunctions.contains(cmd), forceUpright: true)

            default:
                if let mapped = Self.symbolTable[cmd] {
                    return .symbol(
                        mapped.glyph,
                        isOperator: mapped.isOp,
                        isRelation: mapped.isRel,
                        isBigOp: mapped.isBig,
                        forceUpright: mapped.upright
                    )
                }
                // Graceful fallback for unknown commands: display clean readable command name
                return .text(cmd, style: .upright)
            }
        }

        mutating func parseEnvironment(name: String) -> LaTeXNode {
            var rows: [[LaTeXNode]] = []
            var currentRow: [LaTeXNode] = []

            while !isAtEnd {
                skipSpaces()
                if matchesKeyword("\\end") {
                    pos += 4
                    _ = readBracedRawText()
                    break
                }
                let cell = parseSequence(stopTokens: ["&", "\\\\", "\\end"])
                currentRow.append(cell)

                skipSpaces()
                if peek() == "&" {
                    pos += 1
                    continue
                }
                if peek() == "\\" && peek(1) == "\\" {
                    pos += 2
                    // Optional row spacing like \\[4pt]
                    if peek() == "[" {
                        while !isAtEnd && peek() != "]" { pos += 1 }
                        if peek() == "]" { pos += 1 }
                    }
                    rows.append(currentRow)
                    currentRow = []
                    continue
                }
                if matchesKeyword("\\end") {
                    pos += 4
                    _ = readBracedRawText()
                    break
                }
                break
            }

            if !currentRow.isEmpty {
                let allEmpty = currentRow.allSatisfy { $0 == .empty }
                if !allEmpty || rows.isEmpty {
                    rows.append(currentRow)
                }
            }

            let left: String?
            let right: String?
            let alignment: LaTeXMatrixAlignment
            switch name {
            case "pmatrix":
                (left, right, alignment) = ("(", ")", .centered)
            case "bmatrix":
                (left, right, alignment) = ("[", "]", .centered)
            case "Bmatrix":
                (left, right, alignment) = ("{", "}", .centered)
            case "vmatrix":
                (left, right, alignment) = ("|", "|", .centered)
            case "Vmatrix":
                (left, right, alignment) = ("‖", "‖", .centered)
            case "cases", "dcases":
                (left, right, alignment) = ("{", nil, .left)
            case "aligned", "align", "align*", "split", "eqnarray", "eqnarray*":
                (left, right, alignment) = (nil, nil, .alignedPairs)
            case "gather", "gathered", "multline", "multline*":
                (left, right, alignment) = (nil, nil, .centered)
            default:
                (left, right, alignment) = (nil, nil, .centered)
            }

            return .matrix(rows: rows, leftDelim: left, rightDelim: right, alignment: alignment)
        }

        private static let uprightFunctions: Set<String> = [
            "sin", "cos", "tan", "cot", "sec", "csc",
            "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
            "log", "ln", "lg", "exp", "lim", "limsup", "liminf",
            "det", "dim", "ker", "gcd", "lcm", "arg", "deg",
            "min", "max", "sup", "inf", "Pr", "hom", "mod", "bmod", "pmod", "sgn", "rank", "tr"
        ]

        private static let limitFunctions: Set<String> = [
            "lim", "limsup", "liminf", "min", "max", "sup", "inf", "det", "gcd", "Pr"
        ]

        private struct SymbolEntry {
            let glyph: String
            let isOp: Bool
            let isRel: Bool
            let isBig: Bool
            let upright: Bool
        }

        private static let symbolTable: [String: SymbolEntry] = [
            // Lowercase Greek
            "alpha": .init(glyph: "α", isOp: false, isRel: false, isBig: false, upright: false),
            "beta": .init(glyph: "β", isOp: false, isRel: false, isBig: false, upright: false),
            "gamma": .init(glyph: "γ", isOp: false, isRel: false, isBig: false, upright: false),
            "delta": .init(glyph: "δ", isOp: false, isRel: false, isBig: false, upright: false),
            "epsilon": .init(glyph: "ϵ", isOp: false, isRel: false, isBig: false, upright: false),
            "varepsilon": .init(glyph: "ε", isOp: false, isRel: false, isBig: false, upright: false),
            "zeta": .init(glyph: "ζ", isOp: false, isRel: false, isBig: false, upright: false),
            "eta": .init(glyph: "η", isOp: false, isRel: false, isBig: false, upright: false),
            "theta": .init(glyph: "θ", isOp: false, isRel: false, isBig: false, upright: false),
            "vartheta": .init(glyph: "ϑ", isOp: false, isRel: false, isBig: false, upright: false),
            "iota": .init(glyph: "ι", isOp: false, isRel: false, isBig: false, upright: false),
            "kappa": .init(glyph: "κ", isOp: false, isRel: false, isBig: false, upright: false),
            "lambda": .init(glyph: "λ", isOp: false, isRel: false, isBig: false, upright: false),
            "mu": .init(glyph: "μ", isOp: false, isRel: false, isBig: false, upright: false),
            "nu": .init(glyph: "ν", isOp: false, isRel: false, isBig: false, upright: false),
            "xi": .init(glyph: "ξ", isOp: false, isRel: false, isBig: false, upright: false),
            "pi": .init(glyph: "π", isOp: false, isRel: false, isBig: false, upright: false),
            "varpi": .init(glyph: "ϖ", isOp: false, isRel: false, isBig: false, upright: false),
            "rho": .init(glyph: "ρ", isOp: false, isRel: false, isBig: false, upright: false),
            "varrho": .init(glyph: "ϱ", isOp: false, isRel: false, isBig: false, upright: false),
            "sigma": .init(glyph: "σ", isOp: false, isRel: false, isBig: false, upright: false),
            "varsigma": .init(glyph: "ς", isOp: false, isRel: false, isBig: false, upright: false),
            "tau": .init(glyph: "τ", isOp: false, isRel: false, isBig: false, upright: false),
            "upsilon": .init(glyph: "υ", isOp: false, isRel: false, isBig: false, upright: false),
            "phi": .init(glyph: "ϕ", isOp: false, isRel: false, isBig: false, upright: false),
            "varphi": .init(glyph: "φ", isOp: false, isRel: false, isBig: false, upright: false),
            "chi": .init(glyph: "χ", isOp: false, isRel: false, isBig: false, upright: false),
            "psi": .init(glyph: "ψ", isOp: false, isRel: false, isBig: false, upright: false),
            "omega": .init(glyph: "ω", isOp: false, isRel: false, isBig: false, upright: false),

            // Uppercase Greek
            "Gamma": .init(glyph: "Γ", isOp: false, isRel: false, isBig: false, upright: true),
            "Delta": .init(glyph: "Δ", isOp: false, isRel: false, isBig: false, upright: true),
            "Theta": .init(glyph: "Θ", isOp: false, isRel: false, isBig: false, upright: true),
            "Lambda": .init(glyph: "Λ", isOp: false, isRel: false, isBig: false, upright: true),
            "Xi": .init(glyph: "Ξ", isOp: false, isRel: false, isBig: false, upright: true),
            "Pi": .init(glyph: "Π", isOp: false, isRel: false, isBig: false, upright: true),
            "Sigma": .init(glyph: "Σ", isOp: false, isRel: false, isBig: false, upright: true),
            "Upsilon": .init(glyph: "Υ", isOp: false, isRel: false, isBig: false, upright: true),
            "Phi": .init(glyph: "Φ", isOp: false, isRel: false, isBig: false, upright: true),
            "Psi": .init(glyph: "Ψ", isOp: false, isRel: false, isBig: false, upright: true),
            "Omega": .init(glyph: "Ω", isOp: false, isRel: false, isBig: false, upright: true),

            // Big Operators
            "sum": .init(glyph: "∑", isOp: false, isRel: false, isBig: true, upright: true),
            "prod": .init(glyph: "∏", isOp: false, isRel: false, isBig: true, upright: true),
            "coprod": .init(glyph: "∐", isOp: false, isRel: false, isBig: true, upright: true),
            "int": .init(glyph: "∫", isOp: false, isRel: false, isBig: true, upright: true),
            "iint": .init(glyph: "∬", isOp: false, isRel: false, isBig: true, upright: true),
            "iiint": .init(glyph: "∭", isOp: false, isRel: false, isBig: true, upright: true),
            "oint": .init(glyph: "∮", isOp: false, isRel: false, isBig: true, upright: true),
            "bigcup": .init(glyph: "⋃", isOp: false, isRel: false, isBig: true, upright: true),
            "bigcap": .init(glyph: "⋂", isOp: false, isRel: false, isBig: true, upright: true),
            "bigoplus": .init(glyph: "⨁", isOp: false, isRel: false, isBig: true, upright: true),
            "bigotimes": .init(glyph: "⨂", isOp: false, isRel: false, isBig: true, upright: true),
            "bigvee": .init(glyph: "⋁", isOp: false, isRel: false, isBig: true, upright: true),
            "bigwedge": .init(glyph: "⋀", isOp: false, isRel: false, isBig: true, upright: true),

            // Binary Operators
            "pm": .init(glyph: "±", isOp: true, isRel: false, isBig: false, upright: true),
            "mp": .init(glyph: "∓", isOp: true, isRel: false, isBig: false, upright: true),
            "times": .init(glyph: "×", isOp: true, isRel: false, isBig: false, upright: true),
            "div": .init(glyph: "÷", isOp: true, isRel: false, isBig: false, upright: true),
            "cdot": .init(glyph: "·", isOp: true, isRel: false, isBig: false, upright: true),
            "ast": .init(glyph: "∗", isOp: true, isRel: false, isBig: false, upright: true),
            "star": .init(glyph: "⋆", isOp: true, isRel: false, isBig: false, upright: true),
            "circ": .init(glyph: "∘", isOp: true, isRel: false, isBig: false, upright: true),
            "bullet": .init(glyph: "•", isOp: true, isRel: false, isBig: false, upright: true),
            "oplus": .init(glyph: "⊕", isOp: true, isRel: false, isBig: false, upright: true),
            "ominus": .init(glyph: "⊖", isOp: true, isRel: false, isBig: false, upright: true),
            "otimes": .init(glyph: "⊗", isOp: true, isRel: false, isBig: false, upright: true),
            "odot": .init(glyph: "⊙", isOp: true, isRel: false, isBig: false, upright: true),
            "cup": .init(glyph: "∪", isOp: true, isRel: false, isBig: false, upright: true),
            "cap": .init(glyph: "∩", isOp: true, isRel: false, isBig: false, upright: true),
            "setminus": .init(glyph: "∖", isOp: true, isRel: false, isBig: false, upright: true),
            "wedge": .init(glyph: "∧", isOp: true, isRel: false, isBig: false, upright: true),
            "land": .init(glyph: "∧", isOp: true, isRel: false, isBig: false, upright: true),
            "vee": .init(glyph: "∨", isOp: true, isRel: false, isBig: false, upright: true),
            "lor": .init(glyph: "∨", isOp: true, isRel: false, isBig: false, upright: true),

            // Relations
            "leq": .init(glyph: "≤", isOp: false, isRel: true, isBig: false, upright: true),
            "le": .init(glyph: "≤", isOp: false, isRel: true, isBig: false, upright: true),
            "geq": .init(glyph: "≥", isOp: false, isRel: true, isBig: false, upright: true),
            "ge": .init(glyph: "≥", isOp: false, isRel: true, isBig: false, upright: true),
            "neq": .init(glyph: "≠", isOp: false, isRel: true, isBig: false, upright: true),
            "ne": .init(glyph: "≠", isOp: false, isRel: true, isBig: false, upright: true),
            "approx": .init(glyph: "≈", isOp: false, isRel: true, isBig: false, upright: true),
            "equiv": .init(glyph: "≡", isOp: false, isRel: true, isBig: false, upright: true),
            "sim": .init(glyph: "∼", isOp: false, isRel: true, isBig: false, upright: true),
            "simeq": .init(glyph: "≃", isOp: false, isRel: true, isBig: false, upright: true),
            "cong": .init(glyph: "≅", isOp: false, isRel: true, isBig: false, upright: true),
            "propto": .init(glyph: "∝", isOp: false, isRel: true, isBig: false, upright: true),
            "ll": .init(glyph: "≪", isOp: false, isRel: true, isBig: false, upright: true),
            "gg": .init(glyph: "≫", isOp: false, isRel: true, isBig: false, upright: true),
            "subset": .init(glyph: "⊂", isOp: false, isRel: true, isBig: false, upright: true),
            "subseteq": .init(glyph: "⊆", isOp: false, isRel: true, isBig: false, upright: true),
            "supset": .init(glyph: "⊃", isOp: false, isRel: true, isBig: false, upright: true),
            "supseteq": .init(glyph: "⊇", isOp: false, isRel: true, isBig: false, upright: true),
            "in": .init(glyph: "∈", isOp: false, isRel: true, isBig: false, upright: true),
            "notin": .init(glyph: "∉", isOp: false, isRel: true, isBig: false, upright: true),
            "ni": .init(glyph: "∋", isOp: false, isRel: true, isBig: false, upright: true),
            "perp": .init(glyph: "⊥", isOp: false, isRel: true, isBig: false, upright: true),
            "parallel": .init(glyph: "∥", isOp: false, isRel: true, isBig: false, upright: true),
            "mid": .init(glyph: "∣", isOp: false, isRel: true, isBig: false, upright: true),
            "coloneqq": .init(glyph: "≔", isOp: false, isRel: true, isBig: false, upright: true),

            // Arrows
            "to": .init(glyph: "→", isOp: false, isRel: true, isBig: false, upright: true),
            "rightarrow": .init(glyph: "→", isOp: false, isRel: true, isBig: false, upright: true),
            "leftarrow": .init(glyph: "←", isOp: false, isRel: true, isBig: false, upright: true),
            "gets": .init(glyph: "←", isOp: false, isRel: true, isBig: false, upright: true),
            "leftrightarrow": .init(glyph: "↔", isOp: false, isRel: true, isBig: false, upright: true),
            "Rightarrow": .init(glyph: "⇒", isOp: false, isRel: true, isBig: false, upright: true),
            "implies": .init(glyph: "⟹", isOp: false, isRel: true, isBig: false, upright: true),
            "Leftarrow": .init(glyph: "⇐", isOp: false, isRel: true, isBig: false, upright: true),
            "Leftrightarrow": .init(glyph: "⇔", isOp: false, isRel: true, isBig: false, upright: true),
            "iff": .init(glyph: "⟺", isOp: false, isRel: true, isBig: false, upright: true),
            "mapsto": .init(glyph: "↦", isOp: false, isRel: true, isBig: false, upright: true),
            "longrightarrow": .init(glyph: "⟶", isOp: false, isRel: true, isBig: false, upright: true),
            "uparrow": .init(glyph: "↑", isOp: false, isRel: true, isBig: false, upright: true),
            "downarrow": .init(glyph: "↓", isOp: false, isRel: true, isBig: false, upright: true),

            // Misc Symbols & Logic
            "infty": .init(glyph: "∞", isOp: false, isRel: false, isBig: false, upright: true),
            "partial": .init(glyph: "∂", isOp: false, isRel: false, isBig: false, upright: true),
            "nabla": .init(glyph: "∇", isOp: false, isRel: false, isBig: false, upright: true),
            "forall": .init(glyph: "∀", isOp: false, isRel: false, isBig: false, upright: true),
            "exists": .init(glyph: "∃", isOp: false, isRel: false, isBig: false, upright: true),
            "nexists": .init(glyph: "∄", isOp: false, isRel: false, isBig: false, upright: true),
            "neg": .init(glyph: "¬", isOp: false, isRel: false, isBig: false, upright: true),
            "lnot": .init(glyph: "¬", isOp: false, isRel: false, isBig: false, upright: true),
            "emptyset": .init(glyph: "∅", isOp: false, isRel: false, isBig: false, upright: true),
            "varnothing": .init(glyph: "∅", isOp: false, isRel: false, isBig: false, upright: true),
            "therefore": .init(glyph: "∴", isOp: false, isRel: true, isBig: false, upright: true),
            "because": .init(glyph: "∵", isOp: false, isRel: true, isBig: false, upright: true),
            "cdots": .init(glyph: "⋯", isOp: false, isRel: false, isBig: false, upright: true),
            "ldots": .init(glyph: "…", isOp: false, isRel: false, isBig: false, upright: true),
            "dots": .init(glyph: "…", isOp: false, isRel: false, isBig: false, upright: true),
            "vdots": .init(glyph: "⋮", isOp: false, isRel: false, isBig: false, upright: true),
            "ddots": .init(glyph: "⋱", isOp: false, isRel: false, isBig: false, upright: true),
            "angle": .init(glyph: "∠", isOp: false, isRel: false, isBig: false, upright: true),
            "triangle": .init(glyph: "△", isOp: false, isRel: false, isBig: false, upright: true),
            "degree": .init(glyph: "°", isOp: false, isRel: false, isBig: false, upright: true),
            "hbar": .init(glyph: "ℏ", isOp: false, isRel: false, isBig: false, upright: false),
            "ell": .init(glyph: "ℓ", isOp: false, isRel: false, isBig: false, upright: false),
            "Re": .init(glyph: "ℜ", isOp: false, isRel: false, isBig: false, upright: true),
            "Im": .init(glyph: "ℑ", isOp: false, isRel: false, isBig: false, upright: true),
            "aleph": .init(glyph: "ℵ", isOp: false, isRel: false, isBig: false, upright: true),
            "wp": .init(glyph: "℘", isOp: false, isRel: false, isBig: false, upright: true),
            "prime": .init(glyph: "′", isOp: false, isRel: false, isBig: false, upright: true),
            "langle": .init(glyph: "⟨", isOp: false, isRel: false, isBig: false, upright: true),
            "rangle": .init(glyph: "⟩", isOp: false, isRel: false, isBig: false, upright: true),
            "lfloor": .init(glyph: "⌊", isOp: false, isRel: false, isBig: false, upright: true),
            "rfloor": .init(glyph: "⌋", isOp: false, isRel: false, isBig: false, upright: true),
            "lceil": .init(glyph: "⌈", isOp: false, isRel: false, isBig: false, upright: true),
            "rceil": .init(glyph: "⌉", isOp: false, isRel: false, isBig: false, upright: true),
            "vert": .init(glyph: "|", isOp: false, isRel: false, isBig: false, upright: true),
            "Vert": .init(glyph: "‖", isOp: false, isRel: false, isBig: false, upright: true),
            "|": .init(glyph: "‖", isOp: false, isRel: false, isBig: false, upright: true),
            "lbrace": .init(glyph: "{", isOp: false, isRel: false, isBig: false, upright: true),
            "rbrace": .init(glyph: "}", isOp: false, isRel: false, isBig: false, upright: true),
            "backslash": .init(glyph: "\\", isOp: false, isRel: false, isBig: false, upright: true)
        ]
    }
}

// MARK: - CoreGraphics Box-Model LaTeX Typesetter & Retina Renderer

public struct RenderedLaTeXResult {
    public let image: NSImage
    public let size: CGSize
    public let ascent: CGFloat
    public let descent: CGFloat
}

public enum LaTeXMathRenderer {
    private final class CachedRender: NSObject {
        let image: NSImage
        let size: CGSize
        let ascent: CGFloat
        let descent: CGFloat

        init(image: NSImage, size: CGSize, ascent: CGFloat, descent: CGFloat) {
            self.image = image
            self.size = size
            self.ascent = ascent
            self.descent = descent
        }
    }

    private nonisolated(unsafe) static let cache: NSCache<NSString, CachedRender> = {
        let c = NSCache<NSString, CachedRender>()
        c.countLimit = 400
        return c
    }()

    /// Renders a LaTeX math expression into a crisp Retina `@2x` `NSImage` with exact typographic baseline metrics.
    public static func render(
        expression: String,
        fontSize: CGFloat,
        displayMode: Bool,
        isDark: Bool
    ) -> RenderedLaTeXResult {
        let clampedSize = max(10, min(48, fontSize))
        let cacheKey = "\(displayMode ? "D" : "I")|\(isDark ? "K" : "L")|\(Int((clampedSize * 10).rounded()))|\(expression)" as NSString
        if let hit = cache.object(forKey: cacheKey) {
            return RenderedLaTeXResult(image: hit.image, size: hit.size, ascent: hit.ascent, descent: hit.descent)
        }

        let ast = LaTeXParser.parse(expression)
        let inkColor: NSColor = isDark
            ? NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)

        let env = LayoutEnv(fontSize: clampedSize, displayMode: displayMode, style: .normal, color: inkColor)
        let rootBox = layout(ast, env: env)

        let padX: CGFloat = displayMode ? 8 : 2.5
        let padY: CGFloat = displayMode ? 6 : 1.5
        let logicalWidth = max(6, ceil(rootBox.width + padX * 2))
        let totalAscent = max(clampedSize * 0.72, rootBox.ascent + padY)
        let totalDescent = max(clampedSize * 0.22, rootBox.descent + padY)
        let logicalHeight = max(clampedSize, ceil(totalAscent + totalDescent))

        let scale: CGFloat = 2.0
        let pixelW = max(1, Int(ceil(logicalWidth * scale)))
        let pixelH = max(1, Int(ceil(logicalHeight * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            let emptyImg = NSImage(size: CGSize(width: logicalWidth, height: logicalHeight))
            return RenderedLaTeXResult(image: emptyImg, size: emptyImg.size, ascent: totalAscent, descent: totalDescent)
        }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        let baselineY = totalDescent
        rootBox.draw(ctx, CGPoint(x: padX, y: baselineY))

        let nsImage: NSImage
        if let cgImage = ctx.makeImage() {
            nsImage = NSImage(cgImage: cgImage, size: CGSize(width: logicalWidth, height: logicalHeight))
        } else {
            nsImage = NSImage(size: CGSize(width: logicalWidth, height: logicalHeight))
        }

        let entry = CachedRender(
            image: nsImage,
            size: CGSize(width: logicalWidth, height: logicalHeight),
            ascent: totalAscent,
            descent: totalDescent
        )
        cache.setObject(entry, forKey: cacheKey)
        return RenderedLaTeXResult(image: nsImage, size: entry.size, ascent: totalAscent, descent: totalDescent)
    }

    // MARK: - Box Model Layout Engine

    private struct LayoutEnv {
        var fontSize: CGFloat
        var displayMode: Bool
        var style: LaTeXMathFontStyle
        var color: NSColor

        func scaled(_ factor: CGFloat, displayMode: Bool = false) -> LayoutEnv {
            LayoutEnv(
                fontSize: max(8.5, fontSize * factor),
                displayMode: displayMode,
                style: style,
                color: color
            )
        }

        func withStyle(_ newStyle: LaTeXMathFontStyle) -> LayoutEnv {
            LayoutEnv(fontSize: fontSize, displayMode: displayMode, style: newStyle, color: color)
        }

        func withColor(_ newColor: NSColor) -> LayoutEnv {
            LayoutEnv(fontSize: fontSize, displayMode: displayMode, style: style, color: newColor)
        }
    }

    private struct MathBox {
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        let draw: (CGContext, CGPoint) -> Void

        var height: CGFloat { ascent + descent }

        static let empty = MathBox(width: 0, ascent: 0, descent: 0) { _, _ in }
    }

    private static func mathFont(size: CGFloat, style: LaTeXMathFontStyle, forceUpright: Bool) -> NSFont {
        let effectiveStyle: LaTeXMathFontStyle = (forceUpright && style == .normal) ? .upright : style
        switch effectiveStyle {
        case .normal, .italic:
            return NSFont(name: "STIXGeneral-Italic", size: size)
                ?? NSFont(name: "Georgia-Italic", size: size)
                ?? NSFont(name: "Times-Italic", size: size)
                ?? NSFont.systemFont(ofSize: size)
        case .upright, .blackboard, .calligraphic:
            return NSFont(name: "STIXGeneral-Regular", size: size)
                ?? NSFont(name: "Georgia", size: size)
                ?? NSFont(name: "Times-Roman", size: size)
                ?? NSFont.systemFont(ofSize: size)
        case .bold:
            return NSFont(name: "STIXGeneral-Bold", size: size)
                ?? NSFont(name: "Georgia-Bold", size: size)
                ?? NSFont.boldSystemFont(ofSize: size)
        case .boldItalic:
            return NSFont(name: "STIXGeneral-BoldItalic", size: size)
                ?? NSFont(name: "Georgia-BoldItalic", size: size)
                ?? NSFont.boldSystemFont(ofSize: size)
        case .monospace:
            return NSFont(name: "Menlo-Regular", size: size * 0.92)
                ?? NSFont.monospacedSystemFont(ofSize: size * 0.92, weight: .regular)
        case .sansSerif:
            return NSFont.systemFont(ofSize: size * 0.95, weight: .regular)
        }
    }

    private static func mapStyledString(_ text: String, style: LaTeXMathFontStyle) -> String {
        switch style {
        case .blackboard:
            return String(text.map { blackboardMap[$0] ?? $0 })
        case .calligraphic:
            return String(text.map { calligraphicMap[$0] ?? $0 })
        default:
            return text
        }
    }

    private static func textBox(
        _ string: String,
        font: NSFont,
        color: NSColor,
        leftPad: CGFloat = 0,
        rightPad: CGFloat = 0
    ) -> MathBox {
        guard !string.isEmpty else { return .empty }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let attrStr = NSAttributedString(string: string, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let finalAscent = max(ascent * 0.85, bounds.maxY)
        let finalDescent = max(descent * 0.75, max(0, -bounds.minY))
        let totalW = max(rawWidth, bounds.maxX) + leftPad + rightPad
        return MathBox(width: totalW, ascent: finalAscent, descent: finalDescent) { ctx, origin in
            ctx.saveGState()
            ctx.textPosition = CGPoint(x: origin.x + leftPad, y: origin.y)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
    }

    private static func layout(_ node: LaTeXNode, env: LayoutEnv) -> MathBox {
        switch node {
        case .empty:
            return .empty

        case .space(let em):
            return MathBox(width: max(-env.fontSize * 0.2, em * env.fontSize), ascent: 0, descent: 0) { _, _ in }

        case .text(let str, let style):
            let mapped = mapStyledString(str, style: style)
            let f = mathFont(size: env.fontSize, style: style, forceUpright: true)
            return textBox(mapped, font: f, color: env.color)

        case .styled(let style, let body):
            return layout(body, env: env.withStyle(style))

        case .colored(let name, let body):
            let resolved = resolveNamedColor(name) ?? env.color
            return layout(body, env: env.withColor(resolved))

        case .symbol(let glyph, let isOp, let isRel, let isBig, let forceUpright):
            let mapped = mapStyledString(glyph, style: env.style)
            let isBigGlyph = isBig && glyph.count == 1
            let targetSize: CGFloat = isBigGlyph
                ? (env.displayMode ? env.fontSize * 1.62 : env.fontSize * 1.18)
                : env.fontSize
            let f = mathFont(size: targetSize, style: env.style, forceUpright: forceUpright || isBig)
            let pad: CGFloat = isRel ? env.fontSize * 0.24 : (isOp ? env.fontSize * 0.17 : (isBig ? env.fontSize * 0.10 : 0))
            let raw = textBox(mapped, font: f, color: env.color, leftPad: pad, rightPad: pad)
            if isBigGlyph {
                // Vertically center big operators around the math axis (~0.28 em)
                let axis = env.fontSize * 0.28
                let mid = (raw.ascent - raw.descent) * 0.5
                let shift = axis - mid
                return MathBox(
                    width: raw.width,
                    ascent: max(raw.ascent + shift, env.fontSize * 0.7),
                    descent: max(raw.descent - shift, env.fontSize * 0.25)
                ) { ctx, origin in
                    raw.draw(ctx, CGPoint(x: origin.x, y: origin.y + shift))
                }
            }
            return raw

        case .sequence(let items):
            return layoutHorizontal(items, env: env)

        case .fraction(let numNode, let denNode, let showBar):
            let childScale: CGFloat = env.displayMode ? 0.88 : 0.74
            let childEnv = env.scaled(childScale, displayMode: false)
            let numBox = layout(numNode, env: childEnv)
            let denBox = layout(denNode, env: childEnv)

            let axis = env.fontSize * 0.28
            let ruleThickness = max(0.85, env.fontSize * 0.055)
            let gap = env.fontSize * (env.displayMode ? 0.16 : 0.11)
            let horizPad = env.fontSize * 0.12
            let coreWidth = max(numBox.width, denBox.width) + horizPad * 2

            let numBaseline = axis + ruleThickness * 0.5 + gap + numBox.descent
            let denBaseline = axis - ruleThickness * 0.5 - gap - denBox.ascent

            let totalAscent = numBaseline + numBox.ascent
            let totalDescent = max(0, -denBaseline + denBox.descent)
            let outerPad = env.fontSize * 0.08
            let inkColor = env.color

            return MathBox(width: coreWidth + outerPad * 2, ascent: totalAscent, descent: totalDescent) { ctx, origin in
                let numX = origin.x + outerPad + (coreWidth - numBox.width) * 0.5
                let denX = origin.x + outerPad + (coreWidth - denBox.width) * 0.5
                numBox.draw(ctx, CGPoint(x: numX, y: origin.y + numBaseline))
                denBox.draw(ctx, CGPoint(x: denX, y: origin.y + denBaseline))

                if showBar {
                    ctx.saveGState()
                    ctx.setFillColor(inkColor.cgColor)
                    ctx.fill(CGRect(
                        x: origin.x + outerPad,
                        y: origin.y + axis - ruleThickness * 0.5,
                        width: coreWidth,
                        height: ruleThickness
                    ))
                    ctx.restoreGState()
                }
            }

        case .radical(let indexNode, let radicandNode):
            let radBox = layout(radicandNode, env: env)
            let ruleThick = max(0.9, env.fontSize * 0.055)
            let topGap = env.fontSize * 0.14
            let topY = max(radBox.ascent, env.fontSize * 0.72) + topGap
            let bottomY = -radBox.descent
            let hookWidth = max(10, env.fontSize * 0.62)
            let rightPad = env.fontSize * 0.10

            let idxBox = indexNode.map { layout($0, env: env.scaled(0.58)) }
            let idxLead: CGFloat = idxBox.map { max(0, $0.width - hookWidth * 0.35) } ?? 0

            let totalWidth = idxLead + hookWidth + radBox.width + rightPad
            let totalAscent = max(topY + ruleThick, (idxBox?.height ?? 0) + env.fontSize * 0.38)
            let totalDescent = radBox.descent
            let inkColor = env.color

            return MathBox(width: totalWidth, ascent: totalAscent, descent: totalDescent) { ctx, origin in
                let startX = origin.x + idxLead
                let radStartX = startX + hookWidth

                if let idxBox {
                    let idxX = startX + hookWidth * 0.42 - idxBox.width
                    let idxY = origin.y + (topY + bottomY) * 0.45 + env.fontSize * 0.12
                    idxBox.draw(ctx, CGPoint(x: max(origin.x, idxX), y: idxY))
                }

                // Draw crisp vector radical symbol + overbar
                ctx.saveGState()
                ctx.setStrokeColor(inkColor.cgColor)
                ctx.setLineWidth(ruleThick)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)

                let midY = origin.y + bottomY + (topY - bottomY) * 0.38
                let p0 = CGPoint(x: startX + hookWidth * 0.06, y: midY - env.fontSize * 0.04)
                let p1 = CGPoint(x: startX + hookWidth * 0.24, y: midY + env.fontSize * 0.04)
                let p2 = CGPoint(x: startX + hookWidth * 0.50, y: origin.y + bottomY + ruleThick * 0.6)
                let p3 = CGPoint(x: radStartX - hookWidth * 0.08, y: origin.y + topY)
                let p4 = CGPoint(x: radStartX + radBox.width + rightPad * 0.5, y: origin.y + topY)

                ctx.beginPath()
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.addLine(to: p2)
                ctx.addLine(to: p3)
                ctx.addLine(to: p4)
                ctx.strokePath()
                ctx.restoreGState()

                radBox.draw(ctx, CGPoint(x: radStartX, y: origin.y))
            }

        case .script(let baseNode, let supNode, let subNode):
            let baseBox = layout(baseNode, env: env)
            let scriptEnv = env.scaled(0.68, displayMode: false)
            let supBox = supNode.map { layout($0, env: scriptEnv) }
            let subBox = subNode.map { layout($0, env: scriptEnv) }

            let useStackedLimits: Bool = {
                guard env.displayMode else { return false }
                if case .symbol(let g, _, _, let isBig, _) = baseNode, isBig {
                    // Integrals look best with side scripts; sums, products, lim/max/min stack above & below!
                    return !["∫", "∬", "∭", "∮"].contains(g)
                }
                return false
            }()

            if useStackedLimits {
                let gap = env.fontSize * 0.10
                let totalW = max(baseBox.width, max(supBox?.width ?? 0, subBox?.width ?? 0))
                let supY = supBox.map { baseBox.ascent + gap + $0.descent } ?? 0
                let subY = subBox.map { -(baseBox.descent + gap + $0.ascent) } ?? 0
                let totalAscent = supBox.map { supY + $0.ascent } ?? baseBox.ascent
                let totalDescent = subBox.map { -subY + $0.descent } ?? baseBox.descent

                return MathBox(width: totalW, ascent: totalAscent, descent: totalDescent) { ctx, origin in
                    baseBox.draw(ctx, CGPoint(x: origin.x + (totalW - baseBox.width) * 0.5, y: origin.y))
                    if let supBox {
                        supBox.draw(ctx, CGPoint(x: origin.x + (totalW - supBox.width) * 0.5, y: origin.y + supY))
                    }
                    if let subBox {
                        subBox.draw(ctx, CGPoint(x: origin.x + (totalW - subBox.width) * 0.5, y: origin.y + subY))
                    }
                }
            } else {
                let gap = env.fontSize * 0.04
                var supY = max(baseBox.ascent * 0.56, env.fontSize * 0.44)
                var subY = -max(baseBox.descent + env.fontSize * 0.16, env.fontSize * 0.24)
                if let supBox, let subBox {
                    let overlap = (subY + subBox.ascent) - (supY - supBox.descent)
                    if overlap > -env.fontSize * 0.08 {
                        let push = (overlap + env.fontSize * 0.12) * 0.5
                        supY += push
                        subY -= push
                    }
                }
                let scriptWidth = max(supBox?.width ?? 0, subBox?.width ?? 0)
                let totalW = baseBox.width + (scriptWidth > 0 ? gap + scriptWidth : 0)
                let totalAscent = max(baseBox.ascent, supBox.map { supY + $0.ascent } ?? 0)
                let totalDescent = max(baseBox.descent, subBox.map { -subY + $0.descent } ?? 0)

                return MathBox(width: totalW, ascent: totalAscent, descent: totalDescent) { ctx, origin in
                    baseBox.draw(ctx, origin)
                    let sx = origin.x + baseBox.width + gap
                    if let supBox {
                        supBox.draw(ctx, CGPoint(x: sx, y: origin.y + supY))
                    }
                    if let subBox {
                        subBox.draw(ctx, CGPoint(x: sx, y: origin.y + subY))
                    }
                }
            }

        case .delimited(let left, let right, let body):
            let bodyBox = layout(body, env: env)
            let axis = env.fontSize * 0.28
            let halfH = max(
                env.fontSize * 0.62,
                max(bodyBox.ascent - axis, bodyBox.descent + axis) + env.fontSize * 0.08
            )
            let top = axis + halfH
            let bottom = axis - halfH
            let leftBox = delimiterBox(left, top: top, bottom: bottom, fontSize: env.fontSize, color: env.color)
            let rightBox = delimiterBox(right, top: top, bottom: bottom, fontSize: env.fontSize, color: env.color)
            let gap = env.fontSize * 0.06
            let totalW = leftBox.width + (leftBox.width > 0 ? gap : 0) + bodyBox.width + (rightBox.width > 0 ? gap : 0) + rightBox.width
            let totalAscent = max(bodyBox.ascent, top)
            let totalDescent = max(bodyBox.descent, -bottom)

            return MathBox(width: totalW, ascent: totalAscent, descent: totalDescent) { ctx, origin in
                var x = origin.x
                if leftBox.width > 0 {
                    leftBox.draw(ctx, CGPoint(x: x, y: origin.y))
                    x += leftBox.width + gap
                }
                bodyBox.draw(ctx, CGPoint(x: x, y: origin.y))
                x += bodyBox.width + (rightBox.width > 0 ? gap : 0)
                if rightBox.width > 0 {
                    rightBox.draw(ctx, CGPoint(x: x, y: origin.y))
                }
            }

        case .accent(let kind, let body):
            let bodyBox = layout(body, env: env)
            let thick = max(0.85, env.fontSize * 0.052)
            let gap = env.fontSize * 0.12
            let inkColor = env.color

            switch kind {
            case .underline, .underbrace:
                let extra = env.fontSize * (kind == .underbrace ? 0.34 : 0.18)
                return MathBox(width: bodyBox.width, ascent: bodyBox.ascent, descent: bodyBox.descent + extra) { ctx, origin in
                    bodyBox.draw(ctx, origin)
                    ctx.saveGState()
                    ctx.setStrokeColor(inkColor.cgColor)
                    ctx.setLineWidth(thick)
                    let y = origin.y - bodyBox.descent - gap
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: origin.x, y: y))
                    ctx.addLine(to: CGPoint(x: origin.x + bodyBox.width, y: y))
                    ctx.strokePath()
                    ctx.restoreGState()
                }
            default:
                let extra = env.fontSize * 0.30
                return MathBox(width: bodyBox.width, ascent: bodyBox.ascent + extra, descent: bodyBox.descent) { ctx, origin in
                    bodyBox.draw(ctx, origin)
                    ctx.saveGState()
                    ctx.setStrokeColor(inkColor.cgColor)
                    ctx.setFillColor(inkColor.cgColor)
                    ctx.setLineWidth(thick)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)

                    let y = origin.y + bodyBox.ascent + gap
                    let leftX = origin.x + max(0, bodyBox.width * 0.05)
                    let rightX = origin.x + bodyBox.width - max(0, bodyBox.width * 0.05)
                    let midX = origin.x + bodyBox.width * 0.5

                    switch kind {
                    case .bar, .overline, .overbrace:
                        ctx.beginPath()
                        ctx.move(to: CGPoint(x: origin.x, y: y))
                        ctx.addLine(to: CGPoint(x: origin.x + bodyBox.width, y: y))
                        ctx.strokePath()
                    case .hat:
                        let h = env.fontSize * 0.16
                        ctx.beginPath()
                        ctx.move(to: CGPoint(x: leftX, y: y))
                        ctx.addLine(to: CGPoint(x: midX, y: y + h))
                        ctx.addLine(to: CGPoint(x: rightX, y: y))
                        ctx.strokePath()
                    case .vec:
                        let arrowW = env.fontSize * 0.16
                        ctx.beginPath()
                        ctx.move(to: CGPoint(x: leftX, y: y + env.fontSize * 0.06))
                        ctx.addLine(to: CGPoint(x: rightX, y: y + env.fontSize * 0.06))
                        ctx.move(to: CGPoint(x: rightX - arrowW, y: y + env.fontSize * 0.15))
                        ctx.addLine(to: CGPoint(x: rightX, y: y + env.fontSize * 0.06))
                        ctx.addLine(to: CGPoint(x: rightX - arrowW, y: y - env.fontSize * 0.03))
                        ctx.strokePath()
                    case .tilde:
                        let h = env.fontSize * 0.11
                        ctx.beginPath()
                        ctx.move(to: CGPoint(x: leftX, y: y))
                        ctx.addCurve(
                            to: CGPoint(x: rightX, y: y),
                            control1: CGPoint(x: leftX + (rightX - leftX) * 0.33, y: y + h * 1.5),
                            control2: CGPoint(x: leftX + (rightX - leftX) * 0.67, y: y - h * 1.5)
                        )
                        ctx.strokePath()
                    case .dot:
                        let r = max(1.1, env.fontSize * 0.065)
                        ctx.fillEllipse(in: CGRect(x: midX - r, y: y, width: r * 2, height: r * 2))
                    case .ddot:
                        let r = max(1.05, env.fontSize * 0.06)
                        let sep = env.fontSize * 0.14
                        ctx.fillEllipse(in: CGRect(x: midX - sep - r, y: y, width: r * 2, height: r * 2))
                        ctx.fillEllipse(in: CGRect(x: midX + sep - r, y: y, width: r * 2, height: r * 2))
                    default:
                        break
                    }
                    ctx.restoreGState()
                }
            }

        case .matrix(let rows, let leftDelim, let rightDelim, let alignment):
            guard !rows.isEmpty else { return .empty }
            let cellEnv = env.scaled(alignment == .alignedPairs ? 1.0 : 0.92, displayMode: alignment == .alignedPairs ? env.displayMode : false)
            let boxGrid: [[MathBox]] = rows.map { row in row.map { layout($0, env: cellEnv) } }
            let colCount = boxGrid.map(\.count).max() ?? 1

            var colWidths = Array(repeating: CGFloat(0), count: colCount)
            for row in boxGrid {
                for (c, box) in row.enumerated() {
                    colWidths[c] = max(colWidths[c], box.width)
                }
            }

            let colGap: CGFloat = alignment == .alignedPairs ? env.fontSize * 0.22 : env.fontSize * 0.72
            let rowGap: CGFloat = env.fontSize * 0.36
            let rowMetrics: [(ascent: CGFloat, descent: CGFloat)] = boxGrid.map { row in
                let a = max(cellEnv.fontSize * 0.72, row.map(\.ascent).max() ?? 0)
                let d = max(cellEnv.fontSize * 0.24, row.map(\.descent).max() ?? 0)
                return (a, d)
            }

            let gridWidth = colWidths.reduce(0, +) + CGFloat(max(0, colCount - 1)) * colGap
            let totalGridHeight = rowMetrics.reduce(0) { $0 + $1.ascent + $1.descent } + CGFloat(max(0, rowMetrics.count - 1)) * rowGap
            let axis = env.fontSize * 0.28
            let gridTop = axis + totalGridHeight * 0.5
            let gridBottom = axis - totalGridHeight * 0.5

            let gridBox = MathBox(width: gridWidth, ascent: gridTop, descent: max(0, -gridBottom)) { ctx, origin in
                var cursorY = origin.y + gridTop
                for (rIdx, row) in boxGrid.enumerated() {
                    let metric = rowMetrics[rIdx]
                    let baselineY = cursorY - metric.ascent
                    var cursorX = origin.x
                    for cIdx in 0..<colCount {
                        let colW = colWidths[cIdx]
                        if cIdx < row.count {
                            let cell = row[cIdx]
                            let cellX: CGFloat
                            switch alignment {
                            case .centered:
                                cellX = cursorX + (colW - cell.width) * 0.5
                            case .left:
                                cellX = cursorX
                            case .alignedPairs:
                                cellX = (cIdx % 2 == 0) ? (cursorX + colW - cell.width) : cursorX
                            }
                            cell.draw(ctx, CGPoint(x: cellX, y: baselineY))
                        }
                        cursorX += colW + colGap
                    }
                    cursorY -= (metric.ascent + metric.descent + rowGap)
                }
            }

            guard leftDelim != nil || rightDelim != nil else { return gridBox }
            let padTop = gridTop + env.fontSize * 0.08
            let padBottom = gridBottom - env.fontSize * 0.08
            let lBox = leftDelim.map { delimiterBox($0, top: padTop, bottom: padBottom, fontSize: env.fontSize, color: env.color) } ?? .empty
            let rBox = rightDelim.map { delimiterBox($0, top: padTop, bottom: padBottom, fontSize: env.fontSize, color: env.color) } ?? .empty
            let pad = env.fontSize * 0.14
            let totalW = lBox.width + (lBox.width > 0 ? pad : 0) + gridBox.width + (rBox.width > 0 ? pad : 0) + rBox.width
            return MathBox(width: totalW, ascent: max(gridBox.ascent, padTop), descent: max(gridBox.descent, -padBottom)) { ctx, origin in
                var x = origin.x
                if lBox.width > 0 {
                    lBox.draw(ctx, CGPoint(x: x, y: origin.y))
                    x += lBox.width + pad
                }
                gridBox.draw(ctx, CGPoint(x: x, y: origin.y))
                x += gridBox.width + (rBox.width > 0 ? pad : 0)
                if rBox.width > 0 {
                    rBox.draw(ctx, CGPoint(x: x, y: origin.y))
                }
            }
        }
    }

    private static func layoutHorizontal(_ items: [LaTeXNode], env: LayoutEnv) -> MathBox {
        let boxes = items.map { layout($0, env: env) }
        var totalW: CGFloat = 0
        var maxA: CGFloat = 0
        var maxD: CGFloat = 0
        var offsets: [CGFloat] = []
        offsets.reserveCapacity(boxes.count)

        for box in boxes {
            offsets.append(totalW)
            totalW += box.width
            maxA = max(maxA, box.ascent)
            maxD = max(maxD, box.descent)
        }
        return MathBox(width: totalW, ascent: maxA, descent: maxD) { ctx, origin in
            for (box, dx) in zip(boxes, offsets) {
                box.draw(ctx, CGPoint(x: origin.x + dx, y: origin.y))
            }
        }
    }

    /// Draws clean scalable vector delimiters `( )`, `[ ]`, `{ }`, `|`, `‖`, `⟨ ⟩`, `⌊ ⌋`, `⌈ ⌉`.
    private static func delimiterBox(
        _ delim: String,
        top: CGFloat,
        bottom: CGFloat,
        fontSize: CGFloat,
        color: NSColor
    ) -> MathBox {
        guard !delim.isEmpty, delim != "." else { return .empty }
        let totalH = max(fontSize * 0.9, top - bottom)
        let strokeW = max(1.0, min(1.85, fontSize * 0.065))

        let width: CGFloat
        switch delim {
        case "|": width = fontSize * 0.24
        case "‖": width = fontSize * 0.40
        case "{", "}": width = min(fontSize * 0.56, max(fontSize * 0.34, totalH * 0.14))
        case "(", ")", "⟨", "⟩": width = min(fontSize * 0.48, max(fontSize * 0.28, totalH * 0.12))
        default: width = min(fontSize * 0.42, max(fontSize * 0.28, totalH * 0.10))
        }

        return MathBox(width: width, ascent: top, descent: max(0, -bottom)) { ctx, origin in
            ctx.saveGState()
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(strokeW)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let yTop = origin.y + top
            let yBot = origin.y + bottom
            let yMid = (yTop + yBot) * 0.5
            let xL = origin.x + strokeW * 0.8
            let xR = origin.x + width - strokeW * 0.8
            let xM = (xL + xR) * 0.5

            ctx.beginPath()
            switch delim {
            case "(":
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addQuadCurve(to: CGPoint(x: xR, y: yBot), control: CGPoint(x: xL - width * 0.25, y: yMid))
            case ")":
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addQuadCurve(to: CGPoint(x: xL, y: yBot), control: CGPoint(x: xR + width * 0.25, y: yMid))
            case "[":
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
            case "]":
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
            case "⌊":
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
            case "⌋":
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
            case "⌈":
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
            case "⌉":
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
            case "|":
                ctx.move(to: CGPoint(x: xM, y: yTop))
                ctx.addLine(to: CGPoint(x: xM, y: yBot))
            case "‖":
                let sep = max(1.5, width * 0.22)
                ctx.move(to: CGPoint(x: xM - sep, y: yTop))
                ctx.addLine(to: CGPoint(x: xM - sep, y: yBot))
                ctx.move(to: CGPoint(x: xM + sep, y: yTop))
                ctx.addLine(to: CGPoint(x: xM + sep, y: yBot))
            case "⟨":
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addLine(to: CGPoint(x: xL, y: yMid))
                ctx.addLine(to: CGPoint(x: xR, y: yBot))
            case "⟩":
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addLine(to: CGPoint(x: xR, y: yMid))
                ctx.addLine(to: CGPoint(x: xL, y: yBot))
            case "{":
                let r = min(width * 0.45, totalH * 0.14)
                ctx.move(to: CGPoint(x: xR, y: yTop))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yTop - r), control: CGPoint(x: xM, y: yTop))
                ctx.addLine(to: CGPoint(x: xM, y: yMid + r))
                ctx.addQuadCurve(to: CGPoint(x: xL, y: yMid), control: CGPoint(x: xM, y: yMid))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yMid - r), control: CGPoint(x: xM, y: yMid))
                ctx.addLine(to: CGPoint(x: xM, y: yBot + r))
                ctx.addQuadCurve(to: CGPoint(x: xR, y: yBot), control: CGPoint(x: xM, y: yBot))
            case "}":
                let r = min(width * 0.45, totalH * 0.14)
                ctx.move(to: CGPoint(x: xL, y: yTop))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yTop - r), control: CGPoint(x: xM, y: yTop))
                ctx.addLine(to: CGPoint(x: xM, y: yMid + r))
                ctx.addQuadCurve(to: CGPoint(x: xR, y: yMid), control: CGPoint(x: xM, y: yMid))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yMid - r), control: CGPoint(x: xM, y: yMid))
                ctx.addLine(to: CGPoint(x: xM, y: yBot + r))
                ctx.addQuadCurve(to: CGPoint(x: xL, y: yBot), control: CGPoint(x: xM, y: yBot))
            default:
                ctx.move(to: CGPoint(x: xM, y: yTop))
                ctx.addLine(to: CGPoint(x: xM, y: yBot))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    private static func resolveNamedColor(_ name: String) -> NSColor? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("#") {
            return RichNoteConverter.nsColor(fromHex: lower)
        }
        switch lower {
        case "red": return NSColor.systemRed
        case "blue": return NSColor.systemBlue
        case "green": return NSColor.systemGreen
        case "orange": return NSColor.systemOrange
        case "purple", "violet": return NSColor.systemPurple
        case "pink", "magenta": return NSColor.systemPink
        case "teal", "cyan": return NSColor.systemTeal
        case "gray", "grey": return NSColor.secondaryLabelColor
        case "yellow", "gold": return NSColor.systemYellow
        case "black": return NSColor.black
        case "white": return NSColor.white
        default: return nil
        }
    }

    private static let blackboardMap: [Character: Character] = [
        "A": "𝔸", "B": "𝔹", "C": "ℂ", "D": "𝔻", "E": "𝔼", "F": "𝔽", "G": "𝔾",
        "H": "ℍ", "I": "𝕀", "J": "𝕁", "K": "𝕂", "L": "𝕃", "M": "𝕄", "N": "ℕ",
        "O": "𝕆", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "S": "𝕊", "T": "𝕋", "U": "𝕌",
        "V": "𝕍", "W": "𝕎", "X": "𝕏", "Y": "𝕐", "Z": "ℤ"
    ]

    private static let calligraphicMap: [Character: Character] = [
        "A": "𝒜", "B": "ℬ", "C": "𝒞", "D": "𝒟", "E": "ℰ", "F": "ℱ", "G": "𝒢",
        "H": "ℋ", "I": "ℐ", "J": "𝒥", "K": "𝒦", "L": "ℒ", "M": "ℳ", "N": "𝒩",
        "O": "𝒪", "P": "𝒫", "Q": "𝒬", "R": "ℛ", "S": "𝒮", "T": "𝒯", "U": "𝒰",
        "V": "𝒱", "W": "𝒲", "X": "𝒳", "Y": "𝒴", "Z": "𝒵"
    ]
}

// MARK: - Inline LaTeX NSTextAttachment

/// Baseline-aligned Retina inline LaTeX attachment inside `AppleNotesTextView`.
public final class LaTeXInlineAttachment: NSTextAttachment {
    public let expression: String
    public let renderedMetrics: RenderedLaTeXResult

    public init(expression: String, fontSize: CGFloat, isDark: Bool) {
        self.expression = expression
        let rendered = LaTeXMathRenderer.render(
            expression: expression,
            fontSize: fontSize,
            displayMode: false,
            isDark: isDark
        )
        self.renderedMetrics = rendered
        super.init(data: nil, ofType: nil)
        self.image = rendered.image
        self.bounds = CGRect(
            x: 0,
            y: -rendered.descent,
            width: rendered.size.width,
            height: rendered.size.height
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }
}

// MARK: - Display Block LaTeX Equation View (`$$ ... $$`)

/// Interactive Light Paper / Dark Mode LaTeX block equation card with instant live preview and click-to-edit source.
public struct LaTeXBlockView: View {
    @Binding public var expression: String
    public let zoomScale: CGFloat
    public let isReadOnly: Bool
    public let accentColor: Color
    public let onDeleteBlock: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isEditing: Bool = false
    @State private var isHovered: Bool = false
    @State private var didCopyTeX: Bool = false
    @State private var copyFeedbackTask: DispatchWorkItem?
    @FocusState private var isEditorFocused: Bool

    public init(
        expression: Binding<String>,
        zoomScale: CGFloat = 1.0,
        isReadOnly: Bool = false,
        accentColor: Color = .accentColor,
        onDeleteBlock: @escaping () -> Void
    ) {
        self._expression = expression
        self.zoomScale = zoomScale
        self.isReadOnly = isReadOnly
        self.accentColor = accentColor
        self.onDeleteBlock = onDeleteBlock
    }

    private var isDark: Bool { colorScheme == .dark }

    private var displayFontSize: CGFloat {
        max(12, (20 * zoomScale).rounded())
    }

    public var body: some View {
        let _ = l10n.language
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let rendered = trimmed.isEmpty
            ? nil
            : LaTeXMathRenderer.render(
                expression: trimmed,
                fontSize: displayFontSize,
                displayMode: true,
                isDark: isDark
            )

        VStack(alignment: .leading, spacing: 0) {
            // Rendered Display Equation Surface
            ZStack(alignment: .topTrailing) {
                Group {
                    if let rendered {
                        let minScaleWidth = max(1, (rendered.size.width * 0.72).rounded(.up))
                        ViewThatFits(in: .horizontal) {
                            Image(nsImage: rendered.image)
                                .interpolation(.high)
                                .frame(width: rendered.size.width, height: rendered.size.height)
                                .padding(.vertical, 16)
                                .padding(.horizontal, 20)
                                .frame(maxWidth: .infinity, alignment: .center)

                            Image(nsImage: rendered.image)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(
                                    minWidth: minScaleWidth,
                                    idealWidth: minScaleWidth,
                                    maxWidth: rendered.size.width,
                                    maxHeight: rendered.size.height
                                )
                                .padding(.vertical, 14)
                                .padding(.horizontal, 14)
                                .frame(maxWidth: .infinity, alignment: .center)

                            ScrollView(.horizontal, showsIndicators: false) {
                                Image(nsImage: rendered.image)
                                    .interpolation(.high)
                                    .frame(width: rendered.size.width, height: rendered.size.height)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 16)
                                    .padding(.horizontal, 20)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "function")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(accentColor)
                                .frame(width: 26, height: 26)
                                .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                            Text(L10n.t(
                                "点击输入 LaTeX 公式（例如 \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}）",
                                "Click to write a LaTeX equation (e.g. \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2})"
                            ))
                                .font(.system(size: 12.5))
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .padding(.horizontal, 16)
                    }
                }
                .contentShape(Rectangle())
                .aexusPointingHand(!isReadOnly)
                .onTapGesture {
                    guard !isReadOnly else { return }
                    withAnimation(AexusMotion.snappySpring) {
                        isEditing.toggle()
                    }
                    if isEditing {
                        DispatchQueue.main.async { isEditorFocused = true }
                    }
                }

                // Floating Frosted Hover Controls (Edit / Copy LaTeX / Delete)
                if isHovered || isEditing || didCopyTeX {
                    HStack(spacing: 4) {
                        if !isReadOnly {
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    isEditing.toggle()
                                }
                                if isEditing {
                                    DispatchQueue.main.async { isEditorFocused = true }
                                }
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: isEditing ? "checkmark" : "slider.horizontal.3")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(isEditing ? L10n.t("完成", "Done") : L10n.t("编辑公式", "Edit TeX"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(isEditing ? Color.white : AexusTokens.primaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                        .fill(isEditing ? accentColor : AexusTokens.subtleControlFill)
                                )
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isEditing))
                            .aexusPointingHand()
                        }

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(expression, forType: .string)
                            copyFeedbackTask?.cancel()
                            withAnimation(AexusMotion.snappySpring) {
                                didCopyTeX = true
                            }
                            let task = DispatchWorkItem {
                                withAnimation(AexusMotion.microHover) {
                                    didCopyTeX = false
                                }
                            }
                            copyFeedbackTask = task
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: task)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: didCopyTeX ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .semibold))
                                if didCopyTeX {
                                    Text(L10n.t("已拷贝", "Copied"))
                                        .font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .foregroundStyle(didCopyTeX ? accentColor : AexusTokens.secondaryInk)
                            .padding(.horizontal, didCopyTeX ? 7 : 0)
                            .frame(minWidth: 24, minHeight: 23)
                            .background(
                                RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                    .fill(didCopyTeX ? accentColor.opacity(0.14) : AexusTokens.subtleControlFill)
                            )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                        .aexusPointingHand()
                        .help(L10n.t("拷贝 LaTeX 源码", "Copy LaTeX source"))

                        if !isReadOnly {
                            Button(action: onDeleteBlock) {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(AexusTokens.secondaryInk)
                                    .frame(width: 24, height: 23)
                                    .background(
                                        RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous)
                                            .fill(AexusTokens.subtleControlFill)
                                    )
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                            .aexusPointingHand()
                            .help(L10n.t("删除公式块", "Delete equation block"))
                        }
                    }
                    .padding(4)
                    .background(
                        .ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                            .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.7)
                    )
                    .padding(7)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                }
            }

            // Live Source Editor Drawer
            if isEditing && !isReadOnly {
                Rectangle()
                    .fill(AexusTokens.hairline)
                    .frame(height: 0.8)

                HStack(alignment: .top, spacing: 8) {
                    Text("$$")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accentColor)
                        .padding(.top, 5)

                    TextField(#"E = mc^2, \frac{-b \pm \sqrt{b^2-4ac}}{2a}, \sum_{i=1}^n i"#, text: $expression, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .focused($isEditorFocused)
                        .lineLimit(1...6)
                        .padding(.vertical, 4)
                        .onExitCommand {
                            withAnimation(AexusMotion.snappySpring) {
                                isEditing = false
                            }
                        }

                    Text("$$")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accentColor)
                        .padding(.top, 5)

                    AexusKbdBadge("esc", fontSize: 9.5)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(isDark ? Color.black.opacity(0.20) : AexusTokens.warmCanvasBackdrop)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AexusTokens.elevatedCard)
                .shadow(
                    color: Color.black.opacity(isDark ? (isHovered ? 0.22 : 0.12) : (isHovered ? 0.06 : 0.025)),
                    radius: isHovered ? 8 : 4,
                    x: 0,
                    y: isHovered ? 3 : 1
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isEditing
                        ? accentColor.opacity(0.65)
                        : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline),
                    lineWidth: isEditing ? 1.25 : 0.85
                )
        )
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .onAppear {
            if trimmed.isEmpty && !isReadOnly {
                isEditing = true
                DispatchQueue.main.async { isEditorFocused = true }
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
    }
}
