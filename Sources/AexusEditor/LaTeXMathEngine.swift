import Foundation
import AppKit
import CoreText
import CoreGraphics
import SwiftUI
import AexusCore

// MARK: - LaTeX AST

public enum LaTeXMathFontStyle: Hashable, Sendable {
    case normal, upright, italic, bold, boldItalic, blackboard, calligraphic, monospace, sansSerif
}

public enum LaTeXAccentKind: String, Hashable, Sendable {
    case hat, bar, overline, underline, vec, tilde, dot, ddot, overbrace, underbrace
}

public enum LaTeXMatrixAlignment: Hashable, Sendable {
    case centered, left, alignedPairs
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
    case space(CGFloat)
}

// MARK: - Recursive-Descent LaTeX Parser

public enum LaTeXParser {
    public static func parse(_ input: String) -> LaTeXNode {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for (l, r, minLen) in [("$$", "$$", 4), ("$", "$", 2), (#"\["#, #"\]"#, 4), (#"\("#, #"\)"#, 4)] {
            if s.hasPrefix(l) && s.hasSuffix(r) && s.count >= minLen {
                s = String(s.dropFirst(l.count).dropLast(r.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        var parser = ParserState(source: s)
        return parser.parseSequence(stopTokens: [])
    }

    private struct ParserState {
        let chars: [Character]
        var pos = 0

        init(source: String) { self.chars = Array(source) }
        var isAtEnd: Bool { pos >= chars.count }
        func peek(_ offset: Int = 0) -> Character? { pos + offset < chars.count ? chars[pos + offset] : nil }
        mutating func skipSpaces() { while let c = peek(), c == " " || c == "\t" || c == "\n" || c == "\r" { pos += 1 } }

        mutating func readCommandName() -> String {
            pos += 1
            guard let first = peek() else { return "" }
            if !first.isLetter { pos += 1; return String(first) }
            let start = pos
            while let c = peek(), c.isLetter { pos += 1 }
            if peek() == "*" { pos += 1 }
            return String(chars[start..<pos])
        }

        mutating func readBracedRawText() -> String {
            skipSpaces()
            guard peek() == "{" else {
                guard let c = peek() else { return "" }
                pos += 1; return String(c)
            }
            pos += 1
            var depth = 1, out = ""
            while !isAtEnd && depth > 0 {
                let c = chars[pos]; pos += 1
                if c == "\\" && !isAtEnd {
                    let next = chars[pos]
                    if "{%$_&#}".contains(next) { out.append(next); pos += 1; continue }
                    out.append(c)
                } else if c == "{" { depth += 1; out.append(c) }
                else if c == "}" { depth -= 1; if depth > 0 { out.append(c) } }
                else { out.append(c) }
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
                    if stopTokens.contains(String(c)) { break }
                    if c == "\\" && ((stopTokens.contains("\\\\") && peek(1) == "\\")
                        || (stopTokens.contains("\\right") && matchesKeyword("\\right"))
                        || (stopTokens.contains("\\end") && matchesKeyword("\\end"))) { break }
                }
                if matchesKeyword("\\over") {
                    pos += 5
                    let rhs = parseSequence(stopTokens: stopTokens)
                    return .fraction(numerator: items.count == 1 ? items[0] : .sequence(items), denominator: rhs, showBar: true)
                }
                if matchesKeyword("\\choose") {
                    pos += 7
                    let rhs = parseSequence(stopTokens: stopTokens)
                    return .delimited(left: "(", right: ")", body: .fraction(numerator: items.count == 1 ? items[0] : .sequence(items), denominator: rhs, showBar: false))
                }
                let startPos = pos
                if let atom = parseAtomWithScripts() { items.append(atom) }
                else if pos == startPos { pos += 1 }
            }
            return items.isEmpty ? .empty : (items.count == 1 ? items[0] : .sequence(items))
        }

        func matchesKeyword(_ keyword: String) -> Bool {
            let kChars = Array(keyword)
            guard pos + kChars.count <= chars.count else { return false }
            for i in 0..<kChars.count where chars[pos + i] != kChars[i] { return false }
            return pos + kChars.count == chars.count || !chars[pos + kChars.count].isLetter
        }

        mutating func parseAtomWithScripts() -> LaTeXNode? {
            guard let base = parseAtom() else { return nil }
            var sup: LaTeXNode?, sub: LaTeXNode?
            func append(_ slot: inout LaTeXNode?, _ node: LaTeXNode) { slot = slot.map { .sequence([$0, node]) } ?? node }
            while true {
                skipSpaces()
                if peek() == "^" { pos += 1; append(&sup, parseRequiredArgument()) }
                else if peek() == "_" { pos += 1; append(&sub, parseRequiredArgument()) }
                else if peek() == "'" {
                    var primes = ""
                    while peek() == "'" { primes.append("′"); pos += 1 }
                    append(&sup, .symbol(primes, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true))
                } else { break }
            }
            return (sup != nil || sub != nil) ? .script(base: base, superscript: sup, subscriptNode: sub) : base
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
            if c == "{" { pos += 1; let inner = parseSequence(stopTokens: ["}"]); if peek() == "}" { pos += 1 }; return inner }
            if c == "}" { pos += 1; return nil }
            if c == "\\" { return parseCommand() }
            if c == "~" { pos += 1; return .space(0.32) }
            if c.isNumber {
                let start = pos
                while let ch = peek(), ch.isNumber || (ch == "." && (peek(1)?.isNumber ?? false)) { pos += 1 }
                return .symbol(String(chars[start..<pos]), isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
            }
            pos += 1
            switch c {
            case "+": return .symbol("+", isOperator: true, isRelation: false, isBigOp: false, forceUpright: true)
            case "-": return .symbol("−", isOperator: true, isRelation: false, isBigOp: false, forceUpright: true)
            case "=", "<", ">", ":": return .symbol(String(c), isOperator: false, isRelation: true, isBigOp: false, forceUpright: true)
            case ",": return .sequence([.symbol(",", isOperator: false, isRelation: false, isBigOp: false, forceUpright: true), .space(0.16)])
            case ";": return .sequence([.symbol(";", isOperator: false, isRelation: false, isBigOp: false, forceUpright: true), .space(0.18)])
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
                switch readCommandName() {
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
        case "frac", "dfrac", "tfrac", "cfrac": return .fraction(numerator: parseRequiredArgument(), denominator: parseRequiredArgument(), showBar: true)
        case "binom", "dbinom", "tbinom": return .delimited(left: "(", right: ")", body: .fraction(numerator: parseRequiredArgument(), denominator: parseRequiredArgument(), showBar: false))
        case "sqrt": return .radical(index: readOptionalBracketNode(), radicand: parseRequiredArgument())
        case "left":
            let l = parseDelimiterToken(), body = parseSequence(stopTokens: ["\\right"])
            var r = "."; if matchesKeyword("\\right") { pos += 6; r = parseDelimiterToken() }
            return .delimited(left: l, right: r, body: body)
        case "right": _ = parseDelimiterToken(); return .empty
        case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr", "middle":
            let d = parseDelimiterToken(); return d == "." ? .empty : .symbol(d, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
        case "begin":
            let envName = readBracedRawText().trimmingCharacters(in: .whitespacesAndNewlines)
            if envName == "array" { _ = readBracedRawText() }
            return parseEnvironment(name: envName)
        case "end": _ = readBracedRawText(); return .empty
        case "hat", "widehat": return .accent(kind: .hat, body: parseRequiredArgument())
        case "bar": return .accent(kind: .bar, body: parseRequiredArgument())
        case "overline": return .accent(kind: .overline, body: parseRequiredArgument())
        case "underline": return .accent(kind: .underline, body: parseRequiredArgument())
        case "vec", "overrightarrow": return .accent(kind: .vec, body: parseRequiredArgument())
        case "tilde", "widetilde": return .accent(kind: .tilde, body: parseRequiredArgument())
        case "dot": return .accent(kind: .dot, body: parseRequiredArgument())
        case "ddot": return .accent(kind: .ddot, body: parseRequiredArgument())
        case "overbrace": return .accent(kind: .overbrace, body: parseRequiredArgument())
        case "underbrace": return .accent(kind: .underbrace, body: parseRequiredArgument())
        case "text", "textrm", "mbox", "hbox": return .text(readBracedRawText(), style: .upright)
        case "textbf": return .text(readBracedRawText(), style: .bold)
        case "textit": return .text(readBracedRawText(), style: .italic)
        case "texttt": return .text(readBracedRawText(), style: .monospace)
        case "mathrm", "operatorname", "operatorname*": return .styled(style: .upright, body: parseRequiredArgument())
        case "mathit": return .styled(style: .italic, body: parseRequiredArgument())
        case "mathbf", "bf": return .styled(style: .bold, body: parseRequiredArgument())
        case "boldsymbol", "bm": return .styled(style: .boldItalic, body: parseRequiredArgument())
        case "mathbb": return .styled(style: .blackboard, body: parseRequiredArgument())
        case "mathcal", "mathscr": return .styled(style: .calligraphic, body: parseRequiredArgument())
        case "mathsf": return .styled(style: .sansSerif, body: parseRequiredArgument())
        case "mathtt": return .styled(style: .monospace, body: parseRequiredArgument())
        case "textcolor": return .colored(colorName: readBracedRawText(), body: parseRequiredArgument())
        case "color": return .colored(colorName: readBracedRawText(), body: parseSequence(stopTokens: ["}"]))
        case ",", "thinspace": return .space(0.17)
        case ":": return .space(0.22)
        case ";": return .space(0.28)
        case "!": return .space(-0.14)
        case " ": return .space(0.30)
        case "quad": return .space(0.85)
        case "qquad": return .space(1.65)
        case "enspace": return .space(0.50)
        case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "limits", "nolimits", "notag", "nonumber": return .empty
        case "{", "}", "%", "$", "#", "_", "&": return .symbol(cmd, isOperator: false, isRelation: false, isBigOp: false, forceUpright: true)
        case "\\": return .space(0.40)
        case _ where Self.uprightFunctions.contains(cmd): return .symbol(cmd, isOperator: false, isRelation: false, isBigOp: Self.limitFunctions.contains(cmd), forceUpright: true)
        default:
            if let m = Self.symbolTable[cmd] { return .symbol(m.0, isOperator: m.1, isRelation: m.2, isBigOp: m.3, forceUpright: m.4) }
            return .text(cmd, style: .upright)
        }
        }

        mutating func parseEnvironment(name: String) -> LaTeXNode {
            var rows: [[LaTeXNode]] = [], currentRow: [LaTeXNode] = []
            while !isAtEnd {
                skipSpaces()
                if matchesKeyword("\\end") { pos += 4; _ = readBracedRawText(); break }
                currentRow.append(parseSequence(stopTokens: ["&", "\\\\", "\\end"]))
                skipSpaces()
                if peek() == "&" { pos += 1; continue }
                if peek() == "\\" && peek(1) == "\\" {
                    pos += 2
                    if peek() == "[" { while !isAtEnd && peek() != "]" { pos += 1 }; if peek() == "]" { pos += 1 } }
                    rows.append(currentRow); currentRow = []; continue
                }
                if matchesKeyword("\\end") { pos += 4; _ = readBracedRawText(); break }
                break
            }
            if !currentRow.isEmpty && (!currentRow.allSatisfy { $0 == .empty } || rows.isEmpty) { rows.append(currentRow) }
            let (l, r, align): (String?, String?, LaTeXMatrixAlignment)
            switch name {
            case "pmatrix": (l, r, align) = ("(", ")", .centered)
            case "bmatrix": (l, r, align) = ("[", "]", .centered)
            case "Bmatrix": (l, r, align) = ("{", "}", .centered)
            case "vmatrix": (l, r, align) = ("|", "|", .centered)
            case "Vmatrix": (l, r, align) = ("‖", "‖", .centered)
            case "cases", "dcases": (l, r, align) = ("{", nil, .left)
            case "aligned", "align", "align*", "split", "eqnarray", "eqnarray*": (l, r, align) = (nil, nil, .alignedPairs)
            default: (l, r, align) = (nil, nil, .centered)
            }
            return .matrix(rows: rows, leftDelim: l, rightDelim: r, alignment: align)
        }

        private static let uprightFunctions: Set<String> = [
            "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
            "log", "ln", "lg", "exp", "lim", "limsup", "liminf", "det", "dim", "ker", "gcd", "lcm", "arg", "deg",
            "min", "max", "sup", "inf", "Pr", "hom", "mod", "bmod", "pmod", "sgn", "rank", "tr"
        ]
        private static let limitFunctions: Set<String> = ["lim", "limsup", "liminf", "min", "max", "sup", "inf", "det", "gcd", "Pr"]

        // (glyph, isOp, isRel, isBig, upright)
        private static let symbolTable: [String: (String, Bool, Bool, Bool, Bool)] = {
            var t: [String: (String, Bool, Bool, Bool, Bool)] = [:]
            func add(_ items: [(String, String)], op: Bool = false, rel: Bool = false, big: Bool = false, up: Bool = true) {
                for (k, g) in items { t[k] = (g, op, rel, big, up) }
            }
            add([
                ("alpha","α"),("beta","β"),("gamma","γ"),("delta","δ"),("epsilon","ϵ"),("varepsilon","ε"),
                ("zeta","ζ"),("eta","η"),("theta","θ"),("vartheta","ϑ"),("iota","ι"),("kappa","κ"),
                ("lambda","λ"),("mu","μ"),("nu","ν"),("xi","ξ"),("pi","π"),("varpi","ϖ"),("rho","ρ"),
                ("varrho","ϱ"),("sigma","σ"),("varsigma","ς"),("tau","τ"),("upsilon","υ"),("phi","ϕ"),
                ("varphi","φ"),("chi","χ"),("psi","ψ"),("omega","ω"),("hbar","ℏ"),("ell","ℓ")
            ], up: false)
            add([
                ("Gamma","Γ"),("Delta","Δ"),("Theta","Θ"),("Lambda","Λ"),("Xi","Ξ"),("Pi","Π"),
                ("Sigma","Σ"),("Upsilon","Υ"),("Phi","Φ"),("Psi","Ψ"),("Omega","Ω"),
                ("infty","∞"),("partial","∂"),("nabla","∇"),("forall","∀"),("exists","∃"),("nexists","∄"),
                ("neg","¬"),("lnot","¬"),("emptyset","∅"),("varnothing","∅"),("cdots","⋯"),("ldots","…"),
                ("dots","…"),("vdots","⋮"),("ddots","⋱"),("angle","∠"),("triangle","△"),("degree","°"),
                ("Re","ℜ"),("Im","ℑ"),("aleph","ℵ"),("wp","℘"),("prime","′"),("langle","⟨"),("rangle","⟩"),
                ("lfloor","⌊"),("rfloor","⌋"),("lceil","⌈"),("rceil","⌉"),("vert","|"),("Vert","‖"),
                ("|","‖"),("lbrace","{"),("rbrace","}"),("backslash","\\")
            ])
            add([
                ("sum","∑"),("prod","∏"),("coprod","∐"),("int","∫"),("iint","∬"),("iiint","∭"),("oint","∮"),
                ("bigcup","⋃"),("bigcap","⋂"),("bigoplus","⨁"),("bigotimes","⨂"),("bigvee","⋁"),("bigwedge","⋀")
            ], big: true)
            add([
                ("pm","±"),("mp","∓"),("times","×"),("div","÷"),("cdot","·"),("ast","∗"),("star","⋆"),
                ("circ","∘"),("bullet","•"),("oplus","⊕"),("ominus","⊖"),("otimes","⊗"),("odot","⊙"),
                ("cup","∪"),("cap","∩"),("setminus","∖"),("wedge","∧"),("land","∧"),("vee","∨"),("lor","∨")
            ], op: true)
            add([
                ("leq","≤"),("le","≤"),("geq","≥"),("ge","≥"),("neq","≠"),("ne","≠"),("approx","≈"),
                ("equiv","≡"),("sim","∼"),("simeq","≃"),("cong","≅"),("propto","∝"),("ll","≪"),("gg","≫"),
                ("subset","⊂"),("subseteq","⊆"),("supset","⊃"),("supseteq","⊇"),("in","∈"),("notin","∉"),
                ("ni","∋"),("perp","⊥"),("parallel","∥"),("mid","∣"),("coloneqq","≔"),("to","→"),
                ("rightarrow","→"),("leftarrow","←"),("gets","←"),("leftrightarrow","↔"),("Rightarrow","⇒"),
                ("implies","⟹"),("Leftarrow","⇐"),("Leftrightarrow","⇔"),("iff","⟺"),("mapsto","↦"),
                ("longrightarrow","⟶"),("uparrow","↑"),("downarrow","↓"),("therefore","∴"),("because","∵")
            ], rel: true)
            return t
        }()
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
        let image: NSImage; let size: CGSize; let ascent: CGFloat; let descent: CGFloat
        init(image: NSImage, size: CGSize, ascent: CGFloat, descent: CGFloat) {
            self.image = image; self.size = size; self.ascent = ascent; self.descent = descent
        }
    }

    private nonisolated(unsafe) static let cache: NSCache<NSString, CachedRender> = {
        let c = NSCache<NSString, CachedRender>(); c.countLimit = 400; return c
    }()

    public static func render(expression: String, fontSize: CGFloat, displayMode: Bool, isDark: Bool) -> RenderedLaTeXResult {
        let clamped = max(10, min(48, fontSize))
        let key = "\(displayMode ? "D" : "I")|\(isDark ? "K" : "L")|\(Int((clamped * 10).rounded()))|\(expression)" as NSString
        if let hit = cache.object(forKey: key) {
            return RenderedLaTeXResult(image: hit.image, size: hit.size, ascent: hit.ascent, descent: hit.descent)
        }

        let ink = isDark ? NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1) : NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1)
        let rootBox = layout(LaTeXParser.parse(expression), env: LayoutEnv(fontSize: clamped, displayMode: displayMode, style: .normal, color: ink))
        let padX: CGFloat = displayMode ? 8 : 2.5, padY: CGFloat = displayMode ? 6 : 1.5
        let logicalW = max(6, ceil(rootBox.width + padX * 2))
        let totalAscent = max(clamped * 0.72, rootBox.ascent + padY)
        let totalDescent = max(clamped * 0.22, rootBox.descent + padY)
        let logicalH = max(clamped, ceil(totalAscent + totalDescent))
        let scale: CGFloat = 2.0
        let size = CGSize(width: logicalW, height: logicalH)

        guard let ctx = CGContext(
            data: nil, width: max(1, Int(ceil(logicalW * scale))), height: max(1, Int(ceil(logicalH * scale))),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return RenderedLaTeXResult(image: NSImage(size: size), size: size, ascent: totalAscent, descent: totalDescent)
        }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true); ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true); ctx.setShouldSmoothFonts(true)
        rootBox.draw(ctx, CGPoint(x: padX, y: totalDescent))

        let img = ctx.makeImage().map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
        cache.setObject(CachedRender(image: img, size: size, ascent: totalAscent, descent: totalDescent), forKey: key)
        return RenderedLaTeXResult(image: img, size: size, ascent: totalAscent, descent: totalDescent)
    }

    // MARK: - Box Model Layout Engine

    private struct LayoutEnv {
        var fontSize: CGFloat; var displayMode: Bool; var style: LaTeXMathFontStyle; var color: NSColor
        func scaled(_ f: CGFloat, displayMode: Bool = false) -> LayoutEnv { .init(fontSize: max(8.5, fontSize * f), displayMode: displayMode, style: style, color: color) }
        func withStyle(_ s: LaTeXMathFontStyle) -> LayoutEnv { .init(fontSize: fontSize, displayMode: displayMode, style: s, color: color) }
        func withColor(_ c: NSColor) -> LayoutEnv { .init(fontSize: fontSize, displayMode: displayMode, style: style, color: c) }
    }

    private struct MathBox {
        let width: CGFloat; let ascent: CGFloat; let descent: CGFloat
        let draw: (CGContext, CGPoint) -> Void
        var height: CGFloat { ascent + descent }
        static let empty = MathBox(width: 0, ascent: 0, descent: 0) { _, _ in }
    }

    private static func mathFont(size: CGFloat, style: LaTeXMathFontStyle, forceUpright: Bool) -> NSFont {
        switch (forceUpright && style == .normal) ? .upright : style {
        case .normal, .italic: return NSFont(name: "STIXGeneral-Italic", size: size) ?? NSFont(name: "Georgia-Italic", size: size) ?? NSFont(name: "Times-Italic", size: size) ?? .systemFont(ofSize: size)
        case .upright, .blackboard, .calligraphic: return NSFont(name: "STIXGeneral-Regular", size: size) ?? NSFont(name: "Georgia", size: size) ?? NSFont(name: "Times-Roman", size: size) ?? .systemFont(ofSize: size)
        case .bold: return NSFont(name: "STIXGeneral-Bold", size: size) ?? NSFont(name: "Georgia-Bold", size: size) ?? .boldSystemFont(ofSize: size)
        case .boldItalic: return NSFont(name: "STIXGeneral-BoldItalic", size: size) ?? NSFont(name: "Georgia-BoldItalic", size: size) ?? .boldSystemFont(ofSize: size)
        case .monospace: return NSFont(name: "Menlo-Regular", size: size * 0.92) ?? .monospacedSystemFont(ofSize: size * 0.92, weight: .regular)
        case .sansSerif: return .systemFont(ofSize: size * 0.95, weight: .regular)
        }
    }

    private static func mapStyledString(_ text: String, style: LaTeXMathFontStyle) -> String {
        switch style {
        case .blackboard: return String(text.map { blackboardMap[$0] ?? $0 })
        case .calligraphic: return String(text.map { calligraphicMap[$0] ?? $0 })
        default: return text
        }
    }

    private static func textBox(_ string: String, font: NSFont, color: NSColor, leftPad: CGFloat = 0, rightPad: CGFloat = 0) -> MathBox {
        guard !string.isEmpty else { return .empty }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
        var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
        let rawW = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l))
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return MathBox(width: max(rawW, b.maxX) + leftPad + rightPad, ascent: max(a * 0.85, b.maxY), descent: max(d * 0.75, max(0, -b.minY))) { ctx, o in
            ctx.saveGState(); ctx.textPosition = CGPoint(x: o.x + leftPad, y: o.y); CTLineDraw(line, ctx); ctx.restoreGState()
        }
    }

    private static func wrapWithDelimiters(_ body: MathBox, left: String?, right: String?, top: CGFloat, bottom: CGFloat, pad: CGFloat, env: LayoutEnv) -> MathBox {
        let lBox = left.map { delimiterBox($0, top: top, bottom: bottom, fontSize: env.fontSize, color: env.color) } ?? .empty
        let rBox = right.map { delimiterBox($0, top: top, bottom: bottom, fontSize: env.fontSize, color: env.color) } ?? .empty
        let totalW = lBox.width + (lBox.width > 0 ? pad : 0) + body.width + (rBox.width > 0 ? pad : 0) + rBox.width
        return MathBox(width: totalW, ascent: max(body.ascent, top), descent: max(body.descent, -bottom)) { ctx, o in
            var x = o.x
            if lBox.width > 0 { lBox.draw(ctx, CGPoint(x: x, y: o.y)); x += lBox.width + pad }
            body.draw(ctx, CGPoint(x: x, y: o.y))
            x += body.width + (rBox.width > 0 ? pad : 0)
            if rBox.width > 0 { rBox.draw(ctx, CGPoint(x: x, y: o.y)) }
        }
    }

    private static func layout(_ node: LaTeXNode, env: LayoutEnv) -> MathBox {
        switch node {
        case .empty: return .empty
        case .space(let em): return MathBox(width: max(-env.fontSize * 0.2, em * env.fontSize), ascent: 0, descent: 0) { _, _ in }
        case .text(let s, let st): return textBox(mapStyledString(s, style: st), font: mathFont(size: env.fontSize, style: st, forceUpright: true), color: env.color)
        case .styled(let st, let body): return layout(body, env: env.withStyle(st))
        case .colored(let name, let body): return layout(body, env: env.withColor(resolveNamedColor(name) ?? env.color))
        case .sequence(let items): return layoutHorizontal(items, env: env)

        case .symbol(let glyph, let isOp, let isRel, let isBig, let forceUpright):
            let isBigGlyph = isBig && glyph.count == 1
            let size = isBigGlyph ? env.fontSize * (env.displayMode ? 1.62 : 1.18) : env.fontSize
            let pad: CGFloat = isRel ? env.fontSize * 0.24 : (isOp ? env.fontSize * 0.17 : (isBig ? env.fontSize * 0.10 : 0))
            let raw = textBox(mapStyledString(glyph, style: env.style), font: mathFont(size: size, style: env.style, forceUpright: forceUpright || isBig), color: env.color, leftPad: pad, rightPad: pad)
            guard isBigGlyph else { return raw }
            let shift = env.fontSize * 0.28 - (raw.ascent - raw.descent) * 0.5
            return MathBox(width: raw.width, ascent: max(raw.ascent + shift, env.fontSize * 0.7), descent: max(raw.descent - shift, env.fontSize * 0.25)) {
                raw.draw($0, CGPoint(x: $1.x, y: $1.y + shift))
            }

        case .fraction(let numNode, let denNode, let showBar):
            let childEnv = env.scaled(env.displayMode ? 0.88 : 0.74, displayMode: false)
            let num = layout(numNode, env: childEnv), den = layout(denNode, env: childEnv)
            let axis = env.fontSize * 0.28, rule = max(0.85, env.fontSize * 0.055)
            let gap = env.fontSize * (env.displayMode ? 0.16 : 0.11), outer = env.fontSize * 0.08
            let coreW = max(num.width, den.width) + env.fontSize * 0.24
            let numY = axis + rule * 0.5 + gap + num.descent, denY = axis - rule * 0.5 - gap - den.ascent
            return MathBox(width: coreW + outer * 2, ascent: numY + num.ascent, descent: max(0, -denY + den.descent)) { ctx, o in
                num.draw(ctx, CGPoint(x: o.x + outer + (coreW - num.width) * 0.5, y: o.y + numY))
                den.draw(ctx, CGPoint(x: o.x + outer + (coreW - den.width) * 0.5, y: o.y + denY))
                if showBar {
                    ctx.saveGState(); ctx.setFillColor(env.color.cgColor)
                    ctx.fill(CGRect(x: o.x + outer, y: o.y + axis - rule * 0.5, width: coreW, height: rule))
                    ctx.restoreGState()
                }
            }

        case .radical(let indexNode, let radicandNode):
            let rad = layout(radicandNode, env: env)
            let rule = max(0.9, env.fontSize * 0.055), topY = max(rad.ascent, env.fontSize * 0.72) + env.fontSize * 0.14
            let botY = -rad.descent, hookW = max(10, env.fontSize * 0.62), rPad = env.fontSize * 0.10
            let idx = indexNode.map { layout($0, env: env.scaled(0.58)) }
            let idxLead = idx.map { max(0, $0.width - hookW * 0.35) } ?? 0
            return MathBox(width: idxLead + hookW + rad.width + rPad, ascent: max(topY + rule, (idx?.height ?? 0) + env.fontSize * 0.38), descent: rad.descent) { ctx, o in
                let sx = o.x + idxLead, rx = sx + hookW
                if let idx { idx.draw(ctx, CGPoint(x: max(o.x, sx + hookW * 0.42 - idx.width), y: o.y + (topY + botY) * 0.45 + env.fontSize * 0.12)) }
                ctx.saveGState(); ctx.setStrokeColor(env.color.cgColor); ctx.setLineWidth(rule); ctx.setLineCap(.round); ctx.setLineJoin(.round)
                let midY = o.y + botY + (topY - botY) * 0.38
                ctx.beginPath()
                ctx.move(to: CGPoint(x: sx + hookW * 0.06, y: midY - env.fontSize * 0.04))
                ctx.addLine(to: CGPoint(x: sx + hookW * 0.24, y: midY + env.fontSize * 0.04))
                ctx.addLine(to: CGPoint(x: sx + hookW * 0.50, y: o.y + botY + rule * 0.6))
                ctx.addLine(to: CGPoint(x: rx - hookW * 0.08, y: o.y + topY))
                ctx.addLine(to: CGPoint(x: rx + rad.width + rPad * 0.5, y: o.y + topY))
                ctx.strokePath(); ctx.restoreGState()
                rad.draw(ctx, CGPoint(x: rx, y: o.y))
            }

        case .script(let baseNode, let supNode, let subNode):
            let base = layout(baseNode, env: env), sEnv = env.scaled(0.68, displayMode: false)
            let sup = supNode.map { layout($0, env: sEnv) }, sub = subNode.map { layout($0, env: sEnv) }
            let stacked: Bool = {
                guard env.displayMode, case .symbol(let g, _, _, let isBig, _) = baseNode, isBig else { return false }
                return !["∫", "∬", "∭", "∮"].contains(g)
            }()
            if stacked {
                let gap = env.fontSize * 0.10
                let w = max(base.width, max(sup?.width ?? 0, sub?.width ?? 0))
                let supY = sup.map { base.ascent + gap + $0.descent } ?? 0
                let subY = sub.map { -(base.descent + gap + $0.ascent) } ?? 0
                return MathBox(width: w, ascent: sup.map { supY + $0.ascent } ?? base.ascent, descent: sub.map { -subY + $0.descent } ?? base.descent) { ctx, o in
                    base.draw(ctx, CGPoint(x: o.x + (w - base.width) * 0.5, y: o.y))
                    if let sup { sup.draw(ctx, CGPoint(x: o.x + (w - sup.width) * 0.5, y: o.y + supY)) }
                    if let sub { sub.draw(ctx, CGPoint(x: o.x + (w - sub.width) * 0.5, y: o.y + subY)) }
                }
            }
            let gap = env.fontSize * 0.04
            var supY = max(base.ascent * 0.56, env.fontSize * 0.44)
            var subY = -max(base.descent + env.fontSize * 0.16, env.fontSize * 0.24)
            if let sup, let sub {
                let overlap = (subY + sub.ascent) - (supY - sup.descent)
                if overlap > -env.fontSize * 0.08 { let p = (overlap + env.fontSize * 0.12) * 0.5; supY += p; subY -= p }
            }
            let sw = max(sup?.width ?? 0, sub?.width ?? 0)
            return MathBox(width: base.width + (sw > 0 ? gap + sw : 0), ascent: max(base.ascent, sup.map { supY + $0.ascent } ?? 0), descent: max(base.descent, sub.map { -subY + $0.descent } ?? 0)) { ctx, o in
                base.draw(ctx, o)
                let sx = o.x + base.width + gap
                if let sup { sup.draw(ctx, CGPoint(x: sx, y: o.y + supY)) }
                if let sub { sub.draw(ctx, CGPoint(x: sx, y: o.y + subY)) }
            }

        case .delimited(let l, let r, let body):
            let bodyBox = layout(body, env: env)
            let axis = env.fontSize * 0.28
            let halfH = max(env.fontSize * 0.62, max(bodyBox.ascent - axis, bodyBox.descent + axis) + env.fontSize * 0.08)
            return wrapWithDelimiters(bodyBox, left: l, right: r, top: axis + halfH, bottom: axis - halfH, pad: env.fontSize * 0.06, env: env)

        case .accent(let kind, let body):
            let b = layout(body, env: env), thick = max(0.85, env.fontSize * 0.052), gap = env.fontSize * 0.12
            if kind == .underline || kind == .underbrace {
                return MathBox(width: b.width, ascent: b.ascent, descent: b.descent + env.fontSize * (kind == .underbrace ? 0.34 : 0.18)) { ctx, o in
                    b.draw(ctx, o)
                    ctx.saveGState(); ctx.setStrokeColor(env.color.cgColor); ctx.setLineWidth(thick)
                    let y = o.y - b.descent - gap
                    ctx.beginPath(); ctx.move(to: CGPoint(x: o.x, y: y)); ctx.addLine(to: CGPoint(x: o.x + b.width, y: y)); ctx.strokePath(); ctx.restoreGState()
                }
            }
            return MathBox(width: b.width, ascent: b.ascent + env.fontSize * 0.30, descent: b.descent) { ctx, o in
                b.draw(ctx, o)
                ctx.saveGState(); ctx.setStrokeColor(env.color.cgColor); ctx.setFillColor(env.color.cgColor)
                ctx.setLineWidth(thick); ctx.setLineCap(.round); ctx.setLineJoin(.round)
                let y = o.y + b.ascent + gap, lX = o.x + max(0, b.width * 0.05), rX = o.x + b.width - max(0, b.width * 0.05), mX = o.x + b.width * 0.5
                switch kind {
                case .bar, .overline, .overbrace:
                    ctx.beginPath(); ctx.move(to: CGPoint(x: o.x, y: y)); ctx.addLine(to: CGPoint(x: o.x + b.width, y: y)); ctx.strokePath()
                case .hat:
                    ctx.beginPath(); ctx.move(to: CGPoint(x: lX, y: y)); ctx.addLine(to: CGPoint(x: mX, y: y + env.fontSize * 0.16)); ctx.addLine(to: CGPoint(x: rX, y: y)); ctx.strokePath()
                case .vec:
                    let aw = env.fontSize * 0.16, ay = y + env.fontSize * 0.06
                    ctx.beginPath(); ctx.move(to: CGPoint(x: lX, y: ay)); ctx.addLine(to: CGPoint(x: rX, y: ay))
                    ctx.move(to: CGPoint(x: rX - aw, y: y + env.fontSize * 0.15)); ctx.addLine(to: CGPoint(x: rX, y: ay)); ctx.addLine(to: CGPoint(x: rX - aw, y: y - env.fontSize * 0.03)); ctx.strokePath()
                case .tilde:
                    let h = env.fontSize * 0.11
                    ctx.beginPath(); ctx.move(to: CGPoint(x: lX, y: y))
                    ctx.addCurve(to: CGPoint(x: rX, y: y), control1: CGPoint(x: lX + (rX - lX) * 0.33, y: y + h * 1.5), control2: CGPoint(x: lX + (rX - lX) * 0.67, y: y - h * 1.5))
                    ctx.strokePath()
                case .dot:
                    let r = max(1.1, env.fontSize * 0.065)
                    ctx.fillEllipse(in: CGRect(x: mX - r, y: y, width: r * 2, height: r * 2))
                case .ddot:
                    let r = max(1.05, env.fontSize * 0.06), sep = env.fontSize * 0.14
                    ctx.fillEllipse(in: CGRect(x: mX - sep - r, y: y, width: r * 2, height: r * 2))
                    ctx.fillEllipse(in: CGRect(x: mX + sep - r, y: y, width: r * 2, height: r * 2))
                default: break
                }
                ctx.restoreGState()
            }

        case .matrix(let rows, let leftDelim, let rightDelim, let alignment):
            guard !rows.isEmpty else { return .empty }
            let cEnv = env.scaled(alignment == .alignedPairs ? 1.0 : 0.92, displayMode: alignment == .alignedPairs ? env.displayMode : false)
            let grid = rows.map { $0.map { layout($0, env: cEnv) } }
            let cols = grid.map(\.count).max() ?? 1
            var colW = Array(repeating: CGFloat(0), count: cols)
            for row in grid { for (c, box) in row.enumerated() { colW[c] = max(colW[c], box.width) } }
            let colGap = env.fontSize * (alignment == .alignedPairs ? 0.22 : 0.72), rowGap = env.fontSize * 0.36
            let rowM = grid.map { (a: max(cEnv.fontSize * 0.72, $0.map(\.ascent).max() ?? 0), d: max(cEnv.fontSize * 0.24, $0.map(\.descent).max() ?? 0)) }
            let gW = colW.reduce(0, +) + CGFloat(max(0, cols - 1)) * colGap
            let gH = rowM.reduce(0) { $0 + $1.a + $1.d } + CGFloat(max(0, rowM.count - 1)) * rowGap
            let axis = env.fontSize * 0.28, gTop = axis + gH * 0.5, gBot = axis - gH * 0.5
            let gridBox = MathBox(width: gW, ascent: gTop, descent: max(0, -gBot)) { ctx, o in
                var cy = o.y + gTop
                for (rIdx, row) in grid.enumerated() {
                    let m = rowM[rIdx], baseY = cy - m.a
                    var cx = o.x
                    for cIdx in 0..<cols {
                        if cIdx < row.count {
                            let cell = row[cIdx]
                            let x: CGFloat = alignment == .centered ? cx + (colW[cIdx] - cell.width) * 0.5
                                : (alignment == .left ? cx : ((cIdx % 2 == 0) ? (cx + colW[cIdx] - cell.width) : cx))
                            cell.draw(ctx, CGPoint(x: x, y: baseY))
                        }
                        cx += colW[cIdx] + colGap
                    }
                    cy -= (m.a + m.d + rowGap)
                }
            }
            guard leftDelim != nil || rightDelim != nil else { return gridBox }
            return wrapWithDelimiters(gridBox, left: leftDelim, right: rightDelim, top: gTop + env.fontSize * 0.08, bottom: gBot - env.fontSize * 0.08, pad: env.fontSize * 0.14, env: env)
        }
    }

    private static func layoutHorizontal(_ items: [LaTeXNode], env: LayoutEnv) -> MathBox {
        let boxes = items.map { layout($0, env: env) }
        var w: CGFloat = 0, a: CGFloat = 0, d: CGFloat = 0, offsets: [CGFloat] = []
        offsets.reserveCapacity(boxes.count)
        for box in boxes { offsets.append(w); w += box.width; a = max(a, box.ascent); d = max(d, box.descent) }
        return MathBox(width: w, ascent: a, descent: d) { ctx, o in
            for (box, dx) in zip(boxes, offsets) { box.draw(ctx, CGPoint(x: o.x + dx, y: o.y)) }
        }
    }

    private static func delimiterBox(_ delim: String, top: CGFloat, bottom: CGFloat, fontSize: CGFloat, color: NSColor) -> MathBox {
        guard !delim.isEmpty, delim != "." else { return .empty }
        let totalH = max(fontSize * 0.9, top - bottom), strokeW = max(1.0, min(1.85, fontSize * 0.065))
        let width: CGFloat
        switch delim {
        case "|": width = fontSize * 0.24
        case "‖": width = fontSize * 0.40
        case "{", "}": width = min(fontSize * 0.56, max(fontSize * 0.34, totalH * 0.14))
        case "(", ")", "⟨", "⟩": width = min(fontSize * 0.48, max(fontSize * 0.28, totalH * 0.12))
        default: width = min(fontSize * 0.42, max(fontSize * 0.28, totalH * 0.10))
        }

        return MathBox(width: width, ascent: top, descent: max(0, -bottom)) { ctx, o in
            ctx.saveGState(); ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(strokeW); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            let yT = o.y + top, yB = o.y + bottom, yM = (yT + yB) * 0.5
            let xL = o.x + strokeW * 0.8, xR = o.x + width - strokeW * 0.8, xM = (xL + xR) * 0.5
            func poly(_ pts: [(CGFloat, CGFloat)]) {
                guard let first = pts.first else { return }
                ctx.move(to: CGPoint(x: first.0, y: first.1))
                for p in pts.dropFirst() { ctx.addLine(to: CGPoint(x: p.0, y: p.1)) }
            }
            ctx.beginPath()
            switch delim {
            case "(": ctx.move(to: CGPoint(x: xR, y: yT)); ctx.addQuadCurve(to: CGPoint(x: xR, y: yB), control: CGPoint(x: xL - width * 0.25, y: yM))
            case ")": ctx.move(to: CGPoint(x: xL, y: yT)); ctx.addQuadCurve(to: CGPoint(x: xL, y: yB), control: CGPoint(x: xR + width * 0.25, y: yM))
            case "[": poly([(xR, yT), (xL, yT), (xL, yB), (xR, yB)])
            case "]": poly([(xL, yT), (xR, yT), (xR, yB), (xL, yB)])
            case "⌊": poly([(xL, yT), (xL, yB), (xR, yB)])
            case "⌋": poly([(xR, yT), (xR, yB), (xL, yB)])
            case "⌈": poly([(xR, yT), (xL, yT), (xL, yB)])
            case "⌉": poly([(xL, yT), (xR, yT), (xR, yB)])
            case "‖":
                let sep = max(1.5, width * 0.22)
                poly([(xM - sep, yT), (xM - sep, yB)]); poly([(xM + sep, yT), (xM + sep, yB)])
            case "⟨": poly([(xR, yT), (xL, yM), (xR, yB)])
            case "⟩": poly([(xL, yT), (xR, yM), (xL, yB)])
            case "{", "}":
                let r = min(width * 0.45, totalH * 0.14), outerX = delim == "{" ? xR : xL, tipX = delim == "{" ? xL : xR
                ctx.move(to: CGPoint(x: outerX, y: yT))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yT - r), control: CGPoint(x: xM, y: yT))
                ctx.addLine(to: CGPoint(x: xM, y: yM + r))
                ctx.addQuadCurve(to: CGPoint(x: tipX, y: yM), control: CGPoint(x: xM, y: yM))
                ctx.addQuadCurve(to: CGPoint(x: xM, y: yM - r), control: CGPoint(x: xM, y: yM))
                ctx.addLine(to: CGPoint(x: xM, y: yB + r))
                ctx.addQuadCurve(to: CGPoint(x: outerX, y: yB), control: CGPoint(x: xM, y: yB))
            default: poly([(xM, yT), (xM, yB)])
            }
            ctx.strokePath(); ctx.restoreGState()
        }
    }

    private static func resolveNamedColor(_ name: String) -> NSColor? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("#") { return RichNoteConverter.nsColor(fromHex: lower) }
        let map: [String: NSColor] = [
            "red": .systemRed, "blue": .systemBlue, "green": .systemGreen, "orange": .systemOrange,
            "purple": .systemPurple, "violet": .systemPurple, "pink": .systemPink, "magenta": .systemPink,
            "teal": .systemTeal, "cyan": .systemTeal, "gray": .secondaryLabelColor, "grey": .secondaryLabelColor,
            "yellow": .systemYellow, "gold": .systemYellow, "black": .black, "white": .white
        ]
        return map[lower]
    }

    private static let blackboardMap = Dictionary(uniqueKeysWithValues: zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "𝔸𝔹ℂ𝔻𝔼𝔽𝔾ℍ𝕀𝕁𝕂𝕃𝕄ℕ𝕆ℙℚℝ𝕊𝕋𝕌𝕍𝕎𝕏𝕐ℤ"))
    private static let calligraphicMap = Dictionary(uniqueKeysWithValues: zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "𝒜ℬ𝒞𝒟ℰℱ𝒢ℋℐ𝒥𝒦ℒℳ𝒩𝒪𝒫𝒬ℛ𝒮𝒯𝒰𝒱𝒲𝒳𝒴𝒵"))
}

// MARK: - Inline LaTeX NSTextAttachment

public final class LaTeXInlineAttachment: NSTextAttachment {
    public let expression: String
    public let renderedMetrics: RenderedLaTeXResult

    public init(expression: String, fontSize: CGFloat, isDark: Bool) {
        self.expression = expression
        let rendered = LaTeXMathRenderer.render(expression: expression, fontSize: fontSize, displayMode: false, isDark: isDark)
        self.renderedMetrics = rendered
        super.init(data: nil, ofType: nil)
        self.image = rendered.image
        self.bounds = CGRect(x: 0, y: -rendered.descent, width: rendered.size.width, height: rendered.size.height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

// MARK: - Display Block LaTeX Equation View (`$$ ... $$`)

public struct LaTeXBlockView: View {
    @Binding public var expression: String
    public let zoomScale: CGFloat
    public let isReadOnly: Bool
    public let accentColor: Color
    public let onDeleteBlock: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isEditing = false
    @State private var isHovered = false
    @State private var didCopyTeX = false
    @State private var copyFeedbackTask: DispatchWorkItem?
    @FocusState private var isEditorFocused: Bool

    public init(expression: Binding<String>, zoomScale: CGFloat = 1.0, isReadOnly: Bool = false, accentColor: Color = .accentColor, onDeleteBlock: @escaping () -> Void) {
        self._expression = expression; self.zoomScale = zoomScale; self.isReadOnly = isReadOnly
        self.accentColor = accentColor; self.onDeleteBlock = onDeleteBlock
    }

    private var isDark: Bool { colorScheme == .dark }
    private var displayFontSize: CGFloat { max(12, (20 * zoomScale).rounded()) }

    private func toggleEditing() {
        withAnimation(AexusMotion.snappySpring) { isEditing.toggle() }
        if isEditing { DispatchQueue.main.async { isEditorFocused = true } }
    }

    public var body: some View {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let rendered = trimmed.isEmpty ? nil : LaTeXMathRenderer.render(expression: trimmed, fontSize: displayFontSize, displayMode: true, isDark: isDark)

        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let rendered {
                        let minW = max(1, (rendered.size.width * 0.72).rounded(.up))
                        ViewThatFits(in: .horizontal) {
                            Image(nsImage: rendered.image).interpolation(.high)
                                .frame(width: rendered.size.width, height: rendered.size.height)
                                .padding(.vertical, 16).padding(.horizontal, 20).frame(maxWidth: .infinity, alignment: .center)
                            Image(nsImage: rendered.image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                                .frame(minWidth: minW, idealWidth: minW, maxWidth: rendered.size.width, maxHeight: rendered.size.height)
                                .padding(.vertical, 14).padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .center)
                            ScrollView(.horizontal, showsIndicators: false) {
                                Image(nsImage: rendered.image).interpolation(.high)
                                    .frame(width: rendered.size.width, height: rendered.size.height)
                                    .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 16).padding(.horizontal, 20)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "function").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(accentColor)
                                .frame(width: 26, height: 26)
                                .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous))
                            Text(L10n.t("点击输入 LaTeX 公式（例如 \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}）", "Click to write a LaTeX equation (e.g. \\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2})"))
                                .font(.system(size: 12.5)).foregroundStyle(AexusTokens.secondaryInk)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 18).padding(.horizontal, 16)
                    }
                }
                .contentShape(Rectangle())
                .aexusPointingHand(!isReadOnly)
                .onTapGesture { if !isReadOnly { toggleEditing() } }

                if isHovered || isEditing || didCopyTeX {
                    HStack(spacing: 4) {
                        if !isReadOnly {
                            Button(action: toggleEditing) {
                                HStack(spacing: 3.5) {
                                    Image(systemName: isEditing ? "checkmark" : "slider.horizontal.3").font(.system(size: 9.5, weight: .semibold))
                                    Text(isEditing ? L10n.t("完成", "Done") : L10n.t("编辑公式", "Edit TeX")).font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(isEditing ? Color.white : AexusTokens.primaryInk)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(isEditing ? accentColor : AexusTokens.subtleControlFill))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: !isEditing))
                            .aexusPointingHand()
                        }

                        Button {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(expression, forType: .string)
                            copyFeedbackTask?.cancel()
                            withAnimation(AexusMotion.snappySpring) { didCopyTeX = true }
                            let task = DispatchWorkItem { withAnimation(AexusMotion.microHover) { didCopyTeX = false } }
                            copyFeedbackTask = task
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: task)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: didCopyTeX ? "checkmark" : "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                                if didCopyTeX { Text(L10n.t("已拷贝", "Copied")).font(.system(size: 10, weight: .semibold)) }
                            }
                            .foregroundStyle(didCopyTeX ? accentColor : AexusTokens.secondaryInk)
                            .padding(.horizontal, didCopyTeX ? 7 : 0).frame(minWidth: 24, minHeight: 23)
                            .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(didCopyTeX ? accentColor.opacity(0.14) : AexusTokens.subtleControlFill))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                        .aexusPointingHand()
                        .help(L10n.t("拷贝 LaTeX 源码", "Copy LaTeX source"))

                        if !isReadOnly {
                            Button(action: onDeleteBlock) {
                                Image(systemName: "trash").font(.system(size: 10.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                                    .frame(width: 24, height: 23)
                                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                            .aexusPointingHand()
                            .help(L10n.t("删除公式块", "Delete equation block"))
                        }
                    }
                    .padding(4)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous).strokeBorder(AexusTokens.glassBorder, lineWidth: 0.7))
                    .padding(7)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                }
            }

            if isEditing && !isReadOnly {
                Rectangle().fill(AexusTokens.hairline).frame(height: 0.8)
                HStack(alignment: .top, spacing: 8) {
                    Text("$$").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(accentColor).padding(.top, 5)
                    TextField(#"E = mc^2, \frac{-b \pm \sqrt{b^2-4ac}}{2a}, \sum_{i=1}^n i"#, text: $expression, axis: .vertical)
                        .textFieldStyle(.plain).font(.system(size: 12.5, design: .monospaced))
                        .focused($isEditorFocused).lineLimit(1...6).padding(.vertical, 4)
                        .onExitCommand { withAnimation(AexusMotion.snappySpring) { isEditing = false } }
                    Text("$$").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(accentColor).padding(.top, 5)
                    AexusKbdBadge("esc", fontSize: 9.5).padding(.top, 4)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(isDark ? Color.black.opacity(0.20) : AexusTokens.warmCanvasBackdrop)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AexusTokens.elevatedCard)
                .shadow(color: Color.black.opacity(isDark ? (isHovered ? 0.22 : 0.12) : (isHovered ? 0.06 : 0.025)), radius: isHovered ? 8 : 4, x: 0, y: isHovered ? 3 : 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isEditing ? accentColor.opacity(0.65) : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline), lineWidth: isEditing ? 1.25 : 0.85)
        )
        .animation(AexusMotion.microHover, value: isHovered)
        .onHover { isHovered = $0 }
        .onAppear {
            if trimmed.isEmpty && !isReadOnly {
                isEditing = true
                DispatchQueue.main.async { isEditorFocused = true }
            }
        }
        .onDisappear { copyFeedbackTask?.cancel(); copyFeedbackTask = nil }
    }
}
