import Foundation

/// Pure-Swift, zero-dependency formatter that turns raw LaTeX expressions in note titles,
/// snippets, graph node pills, and search previews into clean, human-readable Unicode mathematics.
/// Presentation-only: never mutates stored SQLite/document LaTeX.
public enum LaTeXDisplayFormatter {

    /// Formats a raw title, snippet, or node label for human-readable display.
    public static func formatForDisplay(_ raw: String) -> String {
        guard !raw.isEmpty, raw.contains("\\") || raw.contains("_") || raw.contains("^") || raw.contains("$") else { return raw }
        if !raw.contains("\\") && !raw.contains("$") && !raw.contains("^") && !hasMathScriptCandidate(raw, isSubscript: true) { return raw }

        let text = raw.contains("$") ? formatDollarDelimitedSpans(raw) : raw
        let hasBareTeX = containsRecognizedTeXCommand(text) || text.contains("_{") || text.contains("^{")
        guard hasBareTeX || hasMathScriptCandidate(text, isSubscript: true) || hasMathScriptCandidate(text, isSubscript: false) else { return text }
        return formatMathFragment(text, stripBareBraces: hasBareTeX)
    }

    private static func formatDollarDelimitedSpans(_ input: String) -> String {
        var out = ""; out.reserveCapacity(input.count)
        let chars = Array(input), n = chars.count; var i = 0
        while i < n {
            if chars[i] == "$" && (i == 0 || chars[i - 1] != "\\") {
                let isDouble = (i + 1 < n && chars[i + 1] == "$"), delimLen = isDouble ? 2 : 1, start = i + delimLen
                var j = start, foundEnd: Int? = nil
                while j < n {
                    if chars[j] == "$" && (j == 0 || chars[j - 1] != "\\") && (!isDouble || (j + 1 < n && chars[j + 1] == "$")) { foundEnd = j; break }
                    j += 1
                }
                if let end = foundEnd, end > start {
                    let inner = String(chars[start..<end])
                    if !isLikelyCurrencySpan(inner) {
                        out.append(formatMathFragment(inner, stripBareBraces: true)); i = end + delimLen; continue
                    }
                }
            }
            out.append(chars[i]); i += 1
        }
        return out
    }

    private static func isLikelyCurrencySpan(_ inner: String) -> Bool {
        let t = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return true }
        return t.first?.isNumber == true && t.contains(" ") && !t.contains("\\") && !t.contains("_")
            && !t.contains("^") && !t.contains("=") && !t.contains("+") && !t.contains("-")
    }

    private static func formatMathFragment(_ input: String, stripBareBraces: Bool) -> String {
        var s = input
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("$$") {
            s = String(trimmed.dropFirst(2))
            if s.hasSuffix("$$") { s = String(s.dropLast(2)) }
        } else if trimmed.hasPrefix("$") && trimmed.count >= 2 {
            let candidate = String(trimmed.dropFirst())
            if !isLikelyCurrencySpan(candidate) { s = candidate.hasSuffix("$") ? String(candidate.dropLast()) : candidate }
        }
        s = convertScripts(replaceTeXCommands(expandStructuredCommands(foldEnvironments(s))))
        if stripBareBraces { s = stripMathGroupingBraces(s) }
        return normalizeMathWhitespace(s)
    }

    private static func foldEnvironments(_ input: String) -> String {
        guard input.contains("\\begin{") else { return input }
        var s = input
        if let regex = try? NSRegularExpression(pattern: #"\\begin\{([a-zA-Z*]+)\}([\s\S]*?)\\end\{\1\}"#) {
            for _ in 0..<8 {
                let ns = s as NSString
                guard let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { break }
                s = ns.replacingCharacters(in: m.range, with: renderEnvironment(name: ns.substring(with: m.range(at: 1)), body: ns.substring(with: m.range(at: 2))))
            }
        }
        if s.contains("\\begin{") {
            for (pat, rep) in [
                (#"\\begin\{(?:b|p|v|V|B|small)?matrix\}"#, "["), (#"\\begin\{cases\}"#, "{ "),
                (#"\\begin\{[a-zA-Z*]+\}"#, ""), (#"\\end\{[a-zA-Z*]+\}"#, "")
            ] { s = s.replacingOccurrences(of: pat, with: rep, options: .regularExpression) }
        }
        return s
    }

    private static func renderEnvironment(name: String, body: String) -> String {
        let rows = body.components(separatedBy: "\\\\").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        func joinCols(_ skipEmpty: Bool = false) -> String {
            rows.map { row in
                let cols = row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return (skipEmpty ? cols.filter { !$0.isEmpty } : cols).joined(separator: ", ")
            }.joined(separator: "; ")
        }
        switch name {
        case "bmatrix", "Bmatrix", "matrix", "smallmatrix": return "[\(joinCols())]"
        case "pmatrix": return "(\(joinCols()))"
        case "vmatrix": return "|\(joinCols())|"
        case "Vmatrix": return "‖\(joinCols())‖"
        case "cases": return "{ \(joinCols(true)) }"
        default: return rows.map { $0.replacingOccurrences(of: "&", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "; ")
        }
    }

    private static let combiningAccents: [(Set<String>, String)] = [
        (["vec", "overrightarrow"], "\u{20D7}"), (["hat", "widehat"], "\u{0302}"), (["bar", "overline"], "\u{0304}"),
        (["tilde", "widetilde"], "\u{0303}"), (["dot"], "\u{0307}"), (["ddot"], "\u{0308}")
    ]
    private static let textWrapperCommands: Set<String> = [
        "text", "textrm", "textbf", "textit", "texttt", "mbox", "mathrm", "mathbf", "mathit",
        "mathsf", "mathtt", "mathcal", "mathfrak", "operatorname", "boldsymbol", "bm", "operatorname*"
    ]

    private static func expandStructuredCommands(_ input: String) -> String {
        guard input.contains("\\") else { return input }
        var s = input
        for _ in 0..<5 {
            let before = s
            s = expandCommands(s, names: ["frac", "dfrac", "tfrac", "cfrac"], arity: 2) { args in
                let cn = args[0].trimmingCharacters(in: .whitespaces), cd = args[1].trimmingCharacters(in: .whitespaces)
                let lhs = (cn.count > 1 && (cn.contains("+") || cn.contains("-") || cn.contains(" "))) ? "(\(cn))" : cn
                let rhs = (cd.count > 1 && (cd.contains("+") || cd.contains("-") || cd.contains(" ") || cd.contains("/"))) ? "(\(cd))" : cd
                return "\(lhs)/\(rhs)"
            }
            s = expandCommands(s, names: ["binom", "dbinom", "tbinom"], arity: 2) {
                "C(\($0[0].trimmingCharacters(in: .whitespaces)), \($0[1].trimmingCharacters(in: .whitespaces)))"
            }
            s = expandSqrtCommand(s)
            s = expandCommands(s, names: ["mathbb"], arity: 1) { $0[0].map { blackboardBoldMap[$0] ?? String($0) }.joined() }
            s = expandCommands(s, names: textWrapperCommands, arity: 1, allowStar: true) { $0[0] }
            for (names, scalar) in combiningAccents {
                s = expandCommands(s, names: names, arity: 1) {
                    let t = $0[0].trimmingCharacters(in: .whitespaces); return t.isEmpty ? "" : t + scalar
                }
            }
            s = expandCommands(s, names: ["hspace", "vspace", "phantom", "hphantom", "vphantom", "label", "tag"], arity: 1) { _ in " " }
            s = expandCommands(s, names: ["color", "textcolor"], arity: 1) { _ in "" }
            if s == before { break }
        }
        return s
    }

    private static func readBracedOrSingleArg(chars: [Character], from index: Int) -> (arg: String, nextIndex: Int)? {
        var i = index; while i < chars.count && chars[i].isWhitespace { i += 1 }
        guard i < chars.count else { return nil }
        if chars[i] == "{" {
            var depth = 0, j = i; let start = i + 1
            while j < chars.count {
                if chars[j] == "\\" && j + 1 < chars.count { j += 2; continue }
                if chars[j] == "{" { depth += 1 }
                else if chars[j] == "}" { depth -= 1; if depth == 0 { return (String(chars[start..<j]), j + 1) } }
                j += 1
            }
            return (String(chars[start..<chars.count]), chars.count)
        } else if chars[i] == "\\" {
            var j = i + 1; while j < chars.count && chars[j].isLetter { j += 1 }
            if j == i + 1 && j < chars.count { j += 1 }
            return (String(chars[i..<j]), j)
        }
        return (String(chars[i]), i + 1)
    }

    private static func expandCommands(_ input: String, names: Set<String>, arity: Int, allowStar: Bool = false, transform: ([String]) -> String) -> String {
        guard input.contains("\\") else { return input }
        let chars = Array(input), n = chars.count; var out = "", i = 0; out.reserveCapacity(n)
        while i < n {
            if chars[i] == "\\" {
                var j = i + 1
                while j < n && (chars[j].isLetter || (allowStar && chars[j] == "*")) { j += 1 }
                if names.contains(String(chars[(i + 1)..<j])) {
                    var args: [String] = [], cursor = j, ok = true
                    for _ in 0..<arity {
                        guard let parsed = readBracedOrSingleArg(chars: chars, from: cursor) else { ok = false; break }
                        args.append(parsed.arg); cursor = parsed.nextIndex
                    }
                    if ok { out.append(transform(args)); i = cursor; continue }
                }
            }
            out.append(chars[i]); i += 1
        }
        return out
    }

    private static func expandSqrtCommand(_ input: String) -> String {
        guard input.contains("\\sqrt") else { return input }
        let chars = Array(input), n = chars.count; var out = "", i = 0; out.reserveCapacity(n)
        while i < n {
            if chars[i] == "\\" {
                var j = i + 1; while j < n && chars[j].isLetter { j += 1 }
                if String(chars[(i + 1)..<j]) == "sqrt" {
                    var k = j; while k < n && chars[k].isWhitespace { k += 1 }
                    var degreePrefix = ""
                    if k < n && chars[k] == "[" {
                        var close = k + 1; while close < n && chars[close] != "]" { close += 1 }
                        if close < n {
                            let deg = String(chars[(k + 1)..<close]).trimmingCharacters(in: .whitespaces)
                            degreePrefix = deg == "3" ? "∛" : (deg == "4" ? "∜" : mapScript(deg, map: superscriptMap) + "√")
                            k = close + 1
                        }
                    }
                    if let body = readBracedOrSingleArg(chars: chars, from: k) {
                        let clean = body.arg.trimmingCharacters(in: .whitespaces), radical = degreePrefix.isEmpty ? "√" : degreePrefix
                        out.append((clean.count <= 1 || clean.allSatisfy(\.isNumber)) ? "\(radical)\(clean)" : "\(radical)(\(clean))")
                        i = body.nextIndex; continue
                    }
                }
            }
            out.append(chars[i]); i += 1
        }
        return out
    }

    private static func replaceTeXCommands(_ input: String) -> String {
        guard input.contains("\\") else { return input }
        let chars = Array(input), n = chars.count; var out = "", i = 0; out.reserveCapacity(n)
        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if !next.isLetter {
                    switch next {
                    case ",", ";", ":", " ": out.append(" ")
                    case "!": break
                    case "\\": out.append("; ")
                    case "|": out.append("‖")
                    case "{", "}", "%", "&", "_", "#", "$": out.append(next)
                    default: out.append(chars[i]); out.append(next)
                    }
                    i += 2; continue
                }
                var j = i + 1; while j < n && chars[j].isLetter { j += 1 }
                let cmd = String(chars[(i + 1)..<j])
                if sizingNoOpCommands.contains(cmd) {
                    if (cmd == "left" || cmd == "right") && j < n && chars[j] == "." { j += 1 }
                } else if spacingCommands.contains(cmd) { out.append(" ") }
                else if let sym = texSymbolMap[cmd] { out.append(sym) }
                else if knownTextOperators.contains(cmd) { out.append(cmd) }
                else { out.append(contentsOf: chars[i..<j]) }
                i = j; continue
            }
            out.append(chars[i]); i += 1
        }
        return out
    }

    private static func convertScripts(_ input: String) -> String {
        guard input.contains("_") || input.contains("^") else { return input }
        let chars = Array(input), n = chars.count; var out = "", i = 0; out.reserveCapacity(n)
        while i < n {
            let ch = chars[i]
            if (ch == "^" || ch == "_") && i + 1 < n {
                let isSub = (ch == "_"), map = isSub ? subscriptMap : superscriptMap
                if chars[i + 1] == "{" {
                    if let parsed = readBracedOrSingleArg(chars: chars, from: i + 1) {
                        let inner = parsed.arg.trimmingCharacters(in: .whitespaces)
                        out.append(tryMapScript(inner, map: map) ?? (isSub ? "_\(inner)" : "^(\(inner))"))
                        i = parsed.nextIndex; continue
                    }
                } else if isValidScriptBase(prev: i > 0 ? chars[i - 1] : nil, prev2: i > 1 ? chars[i - 2] : nil, isSubscript: isSub) {
                    if chars[i + 1].isNumber {
                        var j = i + 1; while j < n && chars[j].isNumber { j += 1 }
                        if !isSub || j >= n || !chars[j].isLetter {
                            out.append(mapScript(String(chars[(i + 1)..<j]), map: map)); i = j; continue
                        }
                    } else if let mapped = map[chars[i + 1]], (i + 2 >= n || (!chars[i + 2].isLetter && (!isSub || chars[i + 2] != "_"))) {
                        out.append(mapped); i += 2; continue
                    }
                }
            }
            out.append(ch); i += 1
        }
        return out
    }

    private static func isValidScriptBase(prev: Character?, prev2: Character?, isSubscript: Bool) -> Bool {
        guard let prev else { return false }
        if prev == ")" || prev == "]" || prev == "}" || prev == "‖" || prev == "|" || isUnicodeMathSymbolOrGreek(prev) { return true }
        if prev.isLetter {
            if !isSubscript { return true }
            if let prev2, prev2.isLetter || prev2.isNumber || prev2 == "_" || prev2 == "@" { return false }
            return true
        }
        return !isSubscript && prev.isNumber
    }

    private static func isUnicodeMathSymbolOrGreek(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x0370...0x03FF).contains(v) || (0x2100...0x214F).contains(v) || (0x2200...0x22FF).contains(v)
    }

    private static func tryMapScript(_ text: String, map: [Character: Character]) -> String? {
        guard !text.isEmpty else { return nil }
        var out = ""
        for ch in text where ch != " " { guard let mapped = map[ch] else { return nil }; out.append(mapped) }
        return out.isEmpty ? nil : out
    }

    private static func mapScript(_ text: String, map: [Character: Character]) -> String {
        text.map { map[$0].map(String.init) ?? String($0) }.joined()
    }

    private static func stripMathGroupingBraces(_ input: String) -> String {
        guard input.contains("{") || input.contains("}") else { return input }
        let s = input.replacingOccurrences(of: "{}", with: "")
        return s.contains("{ ") ? s : s.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
    }

    private static func normalizeMathWhitespace(_ input: String) -> String {
        var out = "", prevWasSpace = false; out.reserveCapacity(input.count)
        for ch in input {
            if ch == " " || ch == "\t" { if !prevWasSpace { out.append(" "); prevWasSpace = true } }
            else {
                if (ch == "," || ch == ";") && prevWasSpace && out.last == " " { out.removeLast() }
                out.append(ch); prevWasSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private static func containsRecognizedTeXCommand(_ text: String) -> Bool {
        guard text.contains("\\") else { return false }
        let chars = Array(text), n = chars.count; var i = 0
        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if next == "," || next == ";" || next == ":" || next == "!" || next == "|" || next == "\\" { return true }
                if next.isLetter {
                    var j = i + 1; while j < n && chars[j].isLetter { j += 1 }
                    let cmd = String(chars[(i + 1)..<j])
                    if texSymbolMap[cmd] != nil || spacingCommands.contains(cmd) || sizingNoOpCommands.contains(cmd)
                        || knownTextOperators.contains(cmd) || structuredCommandNames.contains(cmd) { return true }
                    i = j; continue
                }
            }
            i += 1
        }
        return false
    }

    private static func hasMathScriptCandidate(_ text: String, isSubscript: Bool) -> Bool {
        if text.contains(isSubscript ? "_{" : "^{") { return true }
        let chars = Array(text), n = chars.count; guard n >= 3 else { return false }
        let target: Character = isSubscript ? "_" : "^", map = isSubscript ? subscriptMap : superscriptMap
        for i in 1..<(n - 1) where chars[i] == target {
            if isValidScriptBase(prev: chars[i - 1], prev2: i > 1 ? chars[i - 2] : nil, isSubscript: isSubscript) {
                let next = chars[i + 1]
                if next.isNumber { return true }
                if map[next] != nil && (!isSubscript || i + 2 >= n || (!chars[i + 2].isLetter && chars[i + 2] != "_")) { return true }
            }
        }
        return false
    }

    // MARK: - Lookup Tables

    private static let structuredCommandNames: Set<String> = [
        "begin", "end", "frac", "dfrac", "tfrac", "cfrac", "binom", "dbinom", "tbinom", "sqrt", "mathbb",
        "text", "textrm", "textbf", "textit", "texttt", "mbox", "mathrm", "mathbf", "mathit", "mathsf", "mathtt",
        "mathcal", "mathfrak", "operatorname", "boldsymbol", "bm", "vec", "overrightarrow", "hat", "widehat",
        "bar", "overline", "tilde", "widetilde", "dot", "ddot", "hspace", "vspace", "phantom", "hphantom",
        "vphantom", "label", "tag", "color", "textcolor"
    ]
    private static let spacingCommands: Set<String> = ["quad", "qquad", "enspace", "thinspace", "medspace", "thickspace", "negthinspace", "hfill"]
    private static let sizingNoOpCommands: Set<String> = [
        "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr",
        "middle", "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "limits", "nolimits", "nonumber", "notag", "allowbreak"
    ]
    private static let knownTextOperators: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
        "log", "ln", "exp", "det", "dim", "ker", "hom", "deg", "gcd", "lcm", "min", "max", "sup", "inf", "lim",
        "limsup", "liminf", "arg", "Pr", "rank", "tr", "span"
    ]
    private static let blackboardBoldMap: [Character: String] = [
        "R": "ℝ", "C": "ℂ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "P": "ℙ", "H": "ℍ", "F": "𝔽", "E": "𝔼", "K": "𝕂",
        "A": "𝔸", "B": "𝔹", "D": "𝔻", "G": "𝔾", "I": "𝕀", "L": "𝕃", "M": "𝕄", "O": "𝕆", "S": "𝕊", "T": "𝕋",
        "U": "𝕌", "V": "𝕍", "W": "𝕎", "X": "𝕏", "Y": "𝕐", "1": "𝟙"
    ]
    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ",
        "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ", "v": "ᵥ", "x": "ₓ"
    ]
    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "T": "ᵀ", "H": "ᴴ", "A": "ᴬ",
        "B": "ᴮ", "D": "ᴰ", "E": "ᴱ", "G": "ᴳ", "I": "ᴵ", "J": "ᴶ", "K": "ᴷ", "L": "ᴸ", "M": "ᴹ", "N": "ᴺ",
        "O": "ᴼ", "P": "ᴾ", "R": "ᴿ", "U": "ᵁ", "V": "ⱽ", "W": "ᵂ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ",
        "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ", "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "o": "ᵒ", "p": "ᵖ",
        "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ", "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ", "*": "∗"
    ]
    private static let texSymbolMap: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ",
        "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "cap": "∩", "cup": "∪", "bigcap": "⋂", "bigcup": "⋃", "subset": "⊂", "subseteq": "⊆", "nsubseteq": "⊈", "subsetneq": "⊊",
        "supset": "⊃", "supseteq": "⊇", "nsupseteq": "⊉", "in": "∈", "notin": "∉", "ni": "∋", "emptyset": "∅", "varnothing": "∅",
        "setminus": "∖", "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬", "land": "∧", "wedge": "∧",
        "lor": "∨", "vee": "∨", "top": "⊤", "bot": "⊥", "therefore": "∴", "because": "∵", "vdash": "⊢", "models": "⊨",
        "le": "≤", "leq": "≤", "leqslant": "≤", "ge": "≥", "geq": "≥", "geqslant": "≥", "ne": "≠", "neq": "≠", "approx": "≈",
        "equiv": "≡", "cong": "≅", "sim": "∼", "simeq": "≃", "propto": "∝", "ll": "≪", "gg": "≫", "prec": "≺", "succ": "≻",
        "preceq": "≼", "succeq": "≽", "perp": "⊥", "parallel": "∥", "mid": "∣", "nmid": "∤", "asymp": "≍", "doteq": "≐",
        "times": "×", "cdot": "·", "cdots": "⋯", "ldots": "…", "dots": "…", "vdots": "⋮", "ddots": "⋱", "pm": "±", "mp": "∓",
        "div": "÷", "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "•", "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "oslash": "⊘",
        "odot": "⊙", "bigoplus": "⨁", "bigotimes": "⨂", "infty": "∞", "partial": "∂", "nabla": "∇", "sum": "∑", "prod": "∏",
        "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮", "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ",
        "aleph": "ℵ", "wp": "℘", "prime": "′", "degree": "°", "to": "→", "rightarrow": "→", "longrightarrow": "⟶",
        "leftarrow": "←", "longleftarrow": "⟵", "leftrightarrow": "↔", "longleftrightarrow": "⟷", "Rightarrow": "⇒",
        "Longrightarrow": "⟹", "implies": "⇒", "Leftarrow": "⇐", "Longleftarrow": "⟸", "Leftrightarrow": "⇔",
        "Longleftrightarrow": "⟺", "iff": "⇔", "mapsto": "↦", "longmapsto": "⟼", "uparrow": "↑", "downarrow": "↓",
        "updownarrow": "↕", "nearrow": "↗", "searrow": "↘", "swarrow": "↙", "nwarrow": "↖", "hookrightarrow": "↪", "hookleftarrow": "↩",
        "Vert": "‖", "lVert": "‖", "rVert": "‖", "vert": "|", "lvert": "|", "rvert": "|", "langle": "⟨", "rangle": "⟩",
        "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "lbrace": "{", "rbrace": "}", "angle": "∠", "triangle": "△",
        "square": "□", "blacksquare": "■", "diamond": "◇", "dagger": "†", "ddagger": "‡", "colon": ":", "checkmark": "✓"
    ]
}
