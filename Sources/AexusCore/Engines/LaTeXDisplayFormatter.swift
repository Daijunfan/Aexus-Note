import Foundation

/// Pure-Swift, zero-dependency formatter that turns raw LaTeX expressions in note titles,
/// snippets, graph node pills, and search previews into clean, human-readable Unicode mathematics.
///
/// Presentation-only: never mutates stored SQLite/document LaTeX. Fast-paths ordinary prose
/// and intentionally preserves snake_case identifiers (`@djf_mac`, `aexus_notes.sqlite`) and JSON.
public enum LaTeXDisplayFormatter {

    /// Formats a raw title, snippet, or node label for human-readable display.
    /// Ordinary prose without TeX syntax returns immediately with minimal overhead.
    public static func formatForDisplay(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        guard raw.contains("\\") || raw.contains("_") || raw.contains("^") || raw.contains("$") else {
            return raw
        }

        // Fast-guard: if there are no `$`, no `\`, no `^`, and `_` only appears inside
        // multi-letter snake_case words like `@djf_mac` or `aexus_notes`, skip formatting completely.
        if !raw.contains("\\") && !raw.contains("$") && !raw.contains("^") && !hasMathSubscriptCandidate(raw) {
            return raw
        }

        // 1. If the string contains inline/display `$ ... $` or `$$ ... $$` segments mixed with prose,
        //    format each delimited math span while also formatting any bare TeX commands outside.
        let hasInlineMathDelimiters = raw.contains("$")
        var text = raw
        if hasInlineMathDelimiters {
            text = formatDollarDelimitedSpans(text)
        }

        // 2. Check if remaining text contains bare LaTeX/math syntax (e.g. a note starting with a LaTeX block).
        let containsBareTeX = containsRecognizedTeXCommand(text)
            || text.contains("_{")
            || text.contains("^{")
            || hasMathSubscriptCandidate(text)
            || hasMathSuperscriptCandidate(text)

        guard containsBareTeX else {
            return text
        }

        return formatMathFragment(text, stripBareBraces: containsRecognizedTeXCommand(text) || text.contains("_{") || text.contains("^{"))
    }

    // MARK: - Dollar-Delimited Math Spans (`$...$` / `$$...$$`)

    private static func formatDollarDelimitedSpans(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        let chars = Array(input)
        let n = chars.count
        var i = 0

        while i < n {
            if chars[i] == "$" && (i == 0 || chars[i - 1] != "\\") {
                let isDouble = (i + 1 < n && chars[i + 1] == "$")
                let delimLen = isDouble ? 2 : 1
                let start = i + delimLen
                // Find matching closing delimiter
                var j = start
                var foundEnd: Int? = nil
                while j < n {
                    if chars[j] == "$" && (j == 0 || chars[j - 1] != "\\") {
                        if isDouble {
                            if j + 1 < n && chars[j + 1] == "$" {
                                foundEnd = j
                                break
                            }
                        } else {
                            foundEnd = j
                            break
                        }
                    }
                    j += 1
                }
                if let end = foundEnd, end > start {
                    let inner = String(chars[start..<end])
                    // Guard against currency like "$10 and $20"
                    if !isLikelyCurrencySpan(inner) {
                        out.append(formatMathFragment(inner, stripBareBraces: true))
                        i = end + delimLen
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func isLikelyCurrencySpan(_ inner: String) -> Bool {
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        // Currency spans typically start with digits and contain ordinary English words with no math tokens
        if let first = trimmed.first, first.isNumber,
           !trimmed.contains("\\"), !trimmed.contains("_"), !trimmed.contains("^"),
           !trimmed.contains("="), !trimmed.contains("+"), !trimmed.contains("-"),
           trimmed.contains(" ") {
            return true
        }
        return false
    }

    // MARK: - Core Math Fragment Formatter

    private static func formatMathFragment(_ input: String, stripBareBraces: Bool) -> String {
        var s = input

        // 0. Strip stray leading/trailing `$` if the whole fragment is wrapped or truncated mid-formula
        let trimmedDollar = s.trimmingCharacters(in: .whitespaces)
        if trimmedDollar.hasPrefix("$$") {
            s = String(trimmedDollar.dropFirst(2))
            if s.hasSuffix("$$") { s = String(s.dropLast(2)) }
        } else if trimmedDollar.hasPrefix("$") && trimmedDollar.count >= 2 {
            let candidate = String(trimmedDollar.dropFirst())
            if !isLikelyCurrencySpan(candidate) {
                s = candidate
                if s.hasSuffix("$") { s = String(s.dropLast()) }
            }
        }

        // 1. Fold structured environments (`bmatrix`, `pmatrix`, `vmatrix`, `cases`, `aligned`, etc.)
        s = foldEnvironments(s)

        // 2. Expand structured commands with arguments (`\frac`, `\sqrt`, `\mathbb`, `\text`, accents, etc.)
        s = expandStructuredCommands(s)

        // 3. Replace recognized TeX spacing, sizing, Greek, and math symbol commands
        s = replaceTeXCommands(s)

        // 4. Convert superscripts (`^{...}`, `^x`) and subscripts (`_{...}`, `_x`)
        s = convertScripts(s)

        // 5. Strip leftover grouping braces `{` `}` (only in math context)
        if stripBareBraces {
            s = stripMathGroupingBraces(s)
        }

        // 6. Normalize spacing cleanly
        s = normalizeMathWhitespace(s)

        return s
    }

    // MARK: - Step 1: Environment Folding

    private static func foldEnvironments(_ input: String) -> String {
        guard input.contains("\\begin{") else { return input }
        var s = input
        // Repeatedly fold innermost `\begin{env}...\end{env}`
        let envPattern = #"\\begin\{([a-zA-Z*]+)\}([\s\S]*?)\\end\{\1\}"#
        guard let regex = try? NSRegularExpression(pattern: envPattern) else { return s }

        for _ in 0..<8 {
            let ns = s as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let match = regex.firstMatch(in: s, range: range) else { break }
            let envName = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            let replacement = renderEnvironment(name: envName, body: body)
            s = ns.replacingCharacters(in: match.range, with: replacement)
        }

        // Also handle truncated `\begin{bmatrix}...` in short snippets that got cut before `\end{...}`
        if s.contains("\\begin{") {
            s = s.replacingOccurrences(of: #"\\begin\{(?:b|p|v|V|B|small)?matrix\}"#, with: "[", options: .regularExpression)
            s = s.replacingOccurrences(of: #"\\begin\{cases\}"#, with: "{ ", options: .regularExpression)
            s = s.replacingOccurrences(of: #"\\begin\{[a-zA-Z*]+\}"#, with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: #"\\end\{[a-zA-Z*]+\}"#, with: "", options: .regularExpression)
        }
        return s
    }

    private static func renderEnvironment(name: String, body: String) -> String {
        let rows = body
            .components(separatedBy: "\\\\")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        switch name {
        case "bmatrix", "Bmatrix":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "[\(formatted)]"
        case "pmatrix":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "(\(formatted))"
        case "vmatrix":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "|\(formatted)|"
        case "Vmatrix":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "‖\(formatted)‖"
        case "matrix", "smallmatrix":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "[\(formatted)]"
        case "cases":
            let formatted = rows.map { row in
                row.components(separatedBy: "&").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ", ")
            }.joined(separator: "; ")
            return "{ \(formatted) }"
        default:
            let formatted = rows.map { row in
                row.replacingOccurrences(of: "&", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            }.joined(separator: "; ")
            return formatted
        }
    }

    // MARK: - Step 2: Structured Commands (`\frac`, `\sqrt`, `\mathbb`, `\text`, accents)

    private static func expandStructuredCommands(_ input: String) -> String {
        guard input.contains("\\") else { return input }
        var s = input

        // Run a few passes to handle nested `\frac{\sqrt{x}}{2}` cleanly
        for _ in 0..<5 {
            let before = s
            s = expandTwoArgCommand(s, names: ["frac", "dfrac", "tfrac", "cfrac"]) { num, den in
                let cleanNum = num.trimmingCharacters(in: .whitespaces)
                let cleanDen = den.trimmingCharacters(in: .whitespaces)
                let needsNumParens = cleanNum.count > 1 && (cleanNum.contains("+") || cleanNum.contains("-") || cleanNum.contains(" "))
                let needsDenParens = cleanDen.count > 1 && (cleanDen.contains("+") || cleanDen.contains("-") || cleanDen.contains(" ") || cleanDen.contains("/"))
                let lhs = needsNumParens ? "(\(cleanNum))" : cleanNum
                let rhs = needsDenParens ? "(\(cleanDen))" : cleanDen
                return "\(lhs)/\(rhs)"
            }
            s = expandTwoArgCommand(s, names: ["binom", "dbinom", "tbinom"]) { n, k in
                "C(\(n.trimmingCharacters(in: .whitespaces)), \(k.trimmingCharacters(in: .whitespaces)))"
            }
            s = expandSqrtCommand(s)
            s = expandOneArgCommand(s, names: ["mathbb"]) { arg in
                arg.map { blackboardBoldMap[$0] ?? String($0) }.joined()
            }
            s = expandOneArgCommand(s, names: [
                "text", "textrm", "textbf", "textit", "texttt", "mbox",
                "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal", "mathfrak",
                "operatorname", "boldsymbol", "bm", "operatorname*"
            ]) { arg in
                arg
            }
            s = expandOneArgCommand(s, names: ["vec", "overrightarrow"]) { applyCombining($0, scalar: "\u{20D7}") }
            s = expandOneArgCommand(s, names: ["hat", "widehat"]) { applyCombining($0, scalar: "\u{0302}") }
            s = expandOneArgCommand(s, names: ["bar", "overline"]) { applyCombining($0, scalar: "\u{0304}") }
            s = expandOneArgCommand(s, names: ["tilde", "widetilde"]) { applyCombining($0, scalar: "\u{0303}") }
            s = expandOneArgCommand(s, names: ["dot"]) { applyCombining($0, scalar: "\u{0307}") }
            s = expandOneArgCommand(s, names: ["ddot"]) { applyCombining($0, scalar: "\u{0308}") }
            s = expandOneArgCommand(s, names: ["hspace", "vspace", "phantom", "hphantom", "vphantom", "label", "tag"]) { _ in " " }
            s = expandOneArgCommand(s, names: ["color", "textcolor"]) { _ in "" }

            if s == before { break }
        }
        return s
    }

    private static func applyCombining(_ arg: String, scalar: String) -> String {
        let trimmed = arg.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count == 1 {
            return trimmed + scalar
        }
        return trimmed + scalar
    }

    private static func readBracedOrSingleArg(chars: [Character], from index: Int) -> (arg: String, nextIndex: Int)? {
        var i = index
        while i < chars.count && chars[i].isWhitespace { i += 1 }
        guard i < chars.count else { return nil }
        if chars[i] == "{" {
            var depth = 0
            let start = i + 1
            var j = i
            while j < chars.count {
                if chars[j] == "\\" && j + 1 < chars.count {
                    j += 2
                    continue
                }
                if chars[j] == "{" { depth += 1 }
                else if chars[j] == "}" {
                    depth -= 1
                    if depth == 0 {
                        return (String(chars[start..<j]), j + 1)
                    }
                }
                j += 1
            }
            // Unclosed brace (truncated snippet): take remainder
            return (String(chars[start..<chars.count]), chars.count)
        } else if chars[i] == "\\" {
            var j = i + 1
            while j < chars.count && chars[j].isLetter { j += 1 }
            if j == i + 1 && j < chars.count { j += 1 }
            return (String(chars[i..<j]), j)
        } else {
            return (String(chars[i]), i + 1)
        }
    }

    private static func expandOneArgCommand(
        _ input: String,
        names: Set<String>,
        transform: (String) -> String
    ) -> String {
        guard input.contains("\\") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" {
                var j = i + 1
                while j < n && (chars[j].isLetter || chars[j] == "*") { j += 1 }
                let cmd = String(chars[(i + 1)..<j])
                if names.contains(cmd), let parsed = readBracedOrSingleArg(chars: chars, from: j) {
                    out.append(transform(parsed.arg))
                    i = parsed.nextIndex
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func expandTwoArgCommand(
        _ input: String,
        names: Set<String>,
        transform: (String, String) -> String
    ) -> String {
        guard input.contains("\\") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" {
                var j = i + 1
                while j < n && chars[j].isLetter { j += 1 }
                let cmd = String(chars[(i + 1)..<j])
                if names.contains(cmd),
                   let first = readBracedOrSingleArg(chars: chars, from: j),
                   let second = readBracedOrSingleArg(chars: chars, from: first.nextIndex) {
                    out.append(transform(first.arg, second.arg))
                    i = second.nextIndex
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func expandSqrtCommand(_ input: String) -> String {
        guard input.contains("\\sqrt") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" {
                var j = i + 1
                while j < n && chars[j].isLetter { j += 1 }
                let cmd = String(chars[(i + 1)..<j])
                if cmd == "sqrt" {
                    var k = j
                    while k < n && chars[k].isWhitespace { k += 1 }
                    var degreePrefix = ""
                    if k < n && chars[k] == "[" {
                        var close = k + 1
                        while close < n && chars[close] != "]" { close += 1 }
                        if close < n {
                            let deg = String(chars[(k + 1)..<close]).trimmingCharacters(in: .whitespaces)
                            if deg == "3" {
                                degreePrefix = "∛"
                            } else if deg == "4" {
                                degreePrefix = "∜"
                            } else {
                                degreePrefix = toSuperscript(deg) + "√"
                            }
                            k = close + 1
                        }
                    }
                    if let body = readBracedOrSingleArg(chars: chars, from: k) {
                        let clean = body.arg.trimmingCharacters(in: .whitespaces)
                        let radical = degreePrefix.isEmpty ? "√" : degreePrefix
                        if clean.count <= 1 || (clean.allSatisfy { $0.isNumber }) {
                            out.append("\(radical)\(clean)")
                        } else {
                            out.append("\(radical)(\(clean))")
                        }
                        i = body.nextIndex
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    // MARK: - Step 3: TeX Command & Symbol Replacement

    private static func replaceTeXCommands(_ input: String) -> String {
        guard input.contains("\\") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                // Single-character escapes & spacing controls: `\,`, `\;`, `\:`, `\!`, `\ `, `\\`, `\|`, `\{`, `\}`, `\%`, `\&`, `\_`
                if !next.isLetter {
                    switch next {
                    case ",", ";", ":", " ":
                        out.append(" ")
                    case "!":
                        break
                    case "\\":
                        out.append("; ")
                    case "|":
                        out.append("‖")
                    case "{":
                        out.append("{")
                    case "}":
                        out.append("}")
                    case "%", "&", "_", "#", "$":
                        out.append(next)
                    default:
                        out.append(chars[i])
                        out.append(next)
                    }
                    i += 2
                    continue
                }

                // Multi-letter TeX control word `\command`
                var j = i + 1
                while j < n && chars[j].isLetter { j += 1 }
                let cmd = String(chars[(i + 1)..<j])

                if sizingNoOpCommands.contains(cmd) {
                    // Consume optional `.` delimiter after `\left.` / `\right.`
                    if (cmd == "left" || cmd == "right") && j < n && chars[j] == "." {
                        j += 1
                    }
                    i = j
                    continue
                }
                if spacingCommands.contains(cmd) {
                    out.append(" ")
                    i = j
                    continue
                }
                if let sym = texSymbolMap[cmd] {
                    out.append(sym)
                    // Consume single trailing whitespace after control word if followed by another symbol/text cleanly
                    i = j
                    continue
                }
                if knownTextOperators.contains(cmd) {
                    out.append(cmd)
                    i = j
                    continue
                }
                // Unknown control word: preserve as-is (safe for Windows paths / non-math escapes)
                out.append(contentsOf: chars[i..<j])
                i = j
                continue
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    // MARK: - Step 4: Unicode Subscript & Superscript Conversion

    private static func convertScripts(_ input: String) -> String {
        guard input.contains("_") || input.contains("^") else { return input }
        let chars = Array(input)
        let n = chars.count
        var out = ""
        out.reserveCapacity(n)
        var i = 0

        while i < n {
            let ch = chars[i]
            if ch == "^" && i + 1 < n {
                if chars[i + 1] == "{" {
                    if let parsed = readBracedOrSingleArg(chars: chars, from: i + 1) {
                        let inner = parsed.arg.trimmingCharacters(in: .whitespaces)
                        if let converted = tryToSuperscript(inner) {
                            out.append(converted)
                        } else {
                            out.append("^(\(inner))")
                        }
                        i = parsed.nextIndex
                        continue
                    }
                } else if isValidScriptBase(prev: i > 0 ? chars[i - 1] : nil, prev2: i > 1 ? chars[i - 2] : nil, isSubscript: false) {
                    // Consecutive digits (e.g. `R^4`, `2^10`) or single superscript char (`A^T`, `x^n`, `f^*`)
                    if chars[i + 1].isNumber {
                        var j = i + 1
                        while j < n && chars[j].isNumber { j += 1 }
                        let token = String(chars[(i + 1)..<j])
                        out.append(toSuperscript(token))
                        i = j
                        continue
                    } else if let sup = superscriptMap[chars[i + 1]],
                              (i + 2 >= n || !chars[i + 2].isLetter) {
                        out.append(sup)
                        i += 2
                        continue
                    }
                }
            } else if ch == "_" && i + 1 < n {
                if chars[i + 1] == "{" {
                    if let parsed = readBracedOrSingleArg(chars: chars, from: i + 1) {
                        let inner = parsed.arg.trimmingCharacters(in: .whitespaces)
                        if let converted = tryToSubscript(inner) {
                            out.append(converted)
                        } else {
                            out.append("_\(inner)")
                        }
                        i = parsed.nextIndex
                        continue
                    }
                } else if isValidScriptBase(prev: i > 0 ? chars[i - 1] : nil, prev2: i > 1 ? chars[i - 2] : nil, isSubscript: true) {
                    // Math variable followed by digits (`x_1`, `e_2`, `E_12`, `ξ_1`) or single math index letter (`x_i`, `a_n`)
                    if chars[i + 1].isNumber {
                        var j = i + 1
                        while j < n && chars[j].isNumber { j += 1 }
                        // Avoid converting `foo_12bar`
                        if j >= n || !chars[j].isLetter {
                            let token = String(chars[(i + 1)..<j])
                            out.append(toSubscript(token))
                            i = j
                            continue
                        }
                    } else if let sub = subscriptMap[chars[i + 1]],
                              (i + 2 >= n || (!chars[i + 2].isLetter && chars[i + 2] != "_")) {
                        out.append(sub)
                        i += 2
                        continue
                    }
                }
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    /// True if the character before `_` or `^` looks like a mathematical symbol base rather than
    /// a multi-character snake_case identifier like `@djf_mac` or `aexus_notes`.
    private static func isValidScriptBase(prev: Character?, prev2: Character?, isSubscript: Bool) -> Bool {
        guard let prev else { return false }
        if prev == ")" || prev == "]" || prev == "}" || prev == "‖" || prev == "|" {
            return true
        }
        if isUnicodeMathSymbolOrGreek(prev) {
            return true
        }
        if prev.isLetter {
            if !isSubscript {
                // Superscripts like `sin^2`, `cos^2`, `R^4`, `x^2` are safe even after multi-letter math names
                return true
            }
            // For subscripts: require a single isolated math letter (`x_1`, `e_2`, `V_1`, `M_2`),
            // NOT a multi-letter word (`djf_mac`, `aexus_notes`, `user_id`)!
            if let prev2, prev2.isLetter || prev2.isNumber || prev2 == "_" || prev2 == "@" {
                return false
            }
            return true
        }
        if !isSubscript && prev.isNumber {
            return true
        }
        return false
    }

    private static func isUnicodeMathSymbolOrGreek(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x0370...0x03FF).contains(v) // Greek
            || (0x2100...0x214F).contains(v) // Letterlike symbols (ℝ, ℂ, ℕ, ℤ, ℚ, ℓ)
            || (0x2200...0x22FF).contains(v) // Math operators (∑, ∫, ∏)
    }

    private static func tryToSuperscript(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        var out = ""
        for ch in text {
            if ch == " " { continue }
            guard let mapped = superscriptMap[ch] else { return nil }
            out.append(mapped)
        }
        return out.isEmpty ? nil : out
    }

    private static func toSuperscript(_ text: String) -> String {
        text.map { superscriptMap[$0].map(String.init) ?? String($0) }.joined()
    }

    private static func tryToSubscript(_ text: String) -> String? {
        guard !text.isEmpty else { return nil }
        var out = ""
        for ch in text {
            if ch == " " { continue }
            guard let mapped = subscriptMap[ch] else { return nil }
            out.append(mapped)
        }
        return out.isEmpty ? nil : out
    }

    private static func toSubscript(_ text: String) -> String {
        text.map { subscriptMap[$0].map(String.init) ?? String($0) }.joined()
    }

    // MARK: - Step 5 & 6: Brace & Whitespace Cleanup

    private static func stripMathGroupingBraces(_ input: String) -> String {
        guard input.contains("{") || input.contains("}") else { return input }
        // Preserve explicit set/cases braces `{ ... }` that contain spaces or semicolons/commas
        // while removing empty `{}` and tight grouping braces like `{x}` or `{a+b}` left over from TeX.
        var s = input.replacingOccurrences(of: "{}", with: "")
        // Only strip braces that don't look like set-builder `{ x | ... }` or cases `{ a; b }`
        if !s.contains("{ ") {
            s = s.replacingOccurrences(of: "{", with: "")
            s = s.replacingOccurrences(of: "}", with: "")
        }
        return s
    }

    private static func normalizeMathWhitespace(_ input: String) -> String {
        var out = ""
        out.reserveCapacity(input.count)
        var prevWasSpace = false
        for ch in input {
            if ch == " " || ch == "\t" {
                if !prevWasSpace {
                    out.append(" ")
                    prevWasSpace = true
                }
            } else {
                // Remove space immediately before comma or semicolon
                if (ch == "," || ch == ";") && prevWasSpace && out.last == " " {
                    out.removeLast()
                }
                out.append(ch)
                prevWasSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Fast Detection Helpers

    private static func containsRecognizedTeXCommand(_ text: String) -> Bool {
        guard text.contains("\\") else { return false }
        let chars = Array(text)
        let n = chars.count
        var i = 0
        while i < n {
            if chars[i] == "\\" && i + 1 < n {
                let next = chars[i + 1]
                if next == "," || next == ";" || next == ":" || next == "!" || next == "|" || next == "\\" {
                    return true
                }
                if next.isLetter {
                    var j = i + 1
                    while j < n && chars[j].isLetter { j += 1 }
                    let cmd = String(chars[(i + 1)..<j])
                    if texSymbolMap[cmd] != nil
                        || spacingCommands.contains(cmd)
                        || sizingNoOpCommands.contains(cmd)
                        || knownTextOperators.contains(cmd)
                        || structuredCommandNames.contains(cmd) {
                        return true
                    }
                    i = j
                    continue
                }
            }
            i += 1
        }
        return false
    }

    private static func hasMathSubscriptCandidate(_ text: String) -> Bool {
        if text.contains("_{") { return true }
        let chars = Array(text)
        let n = chars.count
        for i in 1..<(n - 1) where chars[i] == "_" {
            if isValidScriptBase(prev: chars[i - 1], prev2: i > 1 ? chars[i - 2] : nil, isSubscript: true) {
                let next = chars[i + 1]
                if next.isNumber {
                    return true
                }
                if subscriptMap[next] != nil && (i + 2 >= n || (!chars[i + 2].isLetter && chars[i + 2] != "_")) {
                    return true
                }
            }
        }
        return false
    }

    private static func hasMathSuperscriptCandidate(_ text: String) -> Bool {
        if text.contains("^{") { return true }
        let chars = Array(text)
        let n = chars.count
        for i in 1..<(n - 1) where chars[i] == "^" {
            if isValidScriptBase(prev: chars[i - 1], prev2: i > 1 ? chars[i - 2] : nil, isSubscript: false) {
                let next = chars[i + 1]
                if next.isNumber || superscriptMap[next] != nil {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Lookup Tables

    private static let structuredCommandNames: Set<String> = [
        "begin", "end", "frac", "dfrac", "tfrac", "cfrac", "binom", "dbinom", "tbinom",
        "sqrt", "mathbb", "text", "textrm", "textbf", "textit", "texttt", "mbox",
        "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal", "mathfrak",
        "operatorname", "boldsymbol", "bm", "vec", "overrightarrow", "hat", "widehat",
        "bar", "overline", "tilde", "widetilde", "dot", "ddot", "hspace", "vspace",
        "phantom", "hphantom", "vphantom", "label", "tag", "color", "textcolor"
    ]

    private static let spacingCommands: Set<String> = [
        "quad", "qquad", "enspace", "thinspace", "medspace", "thickspace", "negthinspace", "hfill"
    ]

    private static let sizingNoOpCommands: Set<String> = [
        "left", "right", "big", "Big", "bigg", "Bigg",
        "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr", "Biggl", "Biggr",
        "middle", "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle",
        "limits", "nolimits", "nonumber", "notag", "allowbreak"
    ]

    private static let knownTextOperators: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "coth",
        "log", "ln", "exp", "det", "dim", "ker", "hom", "deg", "gcd", "lcm",
        "min", "max", "sup", "inf", "lim", "limsup", "liminf", "arg", "Pr", "rank", "tr", "span"
    ]

    private static let blackboardBoldMap: [Character: String] = [
        "R": "ℝ", "C": "ℂ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "P": "ℙ", "H": "ℍ",
        "F": "𝔽", "E": "𝔼", "K": "𝕂", "A": "𝔸", "B": "𝔹", "D": "𝔻", "G": "𝔾",
        "I": "𝕀", "L": "𝕃", "M": "𝕄", "O": "𝕆", "S": "𝕊", "T": "𝕋", "U": "𝕌",
        "V": "𝕍", "W": "𝕎", "X": "𝕏", "Y": "𝕐", "1": "𝟙"
    ]

    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ",
        "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ", "o": "ₒ",
        "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ",
        "v": "ᵥ", "x": "ₓ"
    ]

    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "n": "ⁿ", "i": "ⁱ", "T": "ᵀ", "H": "ᴴ", "A": "ᴬ",
        "B": "ᴮ", "D": "ᴰ", "E": "ᴱ", "G": "ᴳ", "I": "ᴵ",
        "J": "ᴶ", "K": "ᴷ", "L": "ᴸ", "M": "ᴹ", "N": "ᴺ",
        "O": "ᴼ", "P": "ᴾ", "R": "ᴿ", "U": "ᵁ", "V": "ⱽ",
        "W": "ᵂ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ",
        "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ",
        "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "o": "ᵒ", "p": "ᵖ",
        "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ", "v": "ᵛ",
        "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ", "*": "∗"
    ]

    private static let texSymbolMap: [String: String] = [
        // Lowercase Greek
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "omicron": "ο", "pi": "π", "varpi": "ϖ", "rho": "ρ",
        "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ",
        "psi": "ψ", "omega": "ω",
        // Uppercase Greek
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Set theory & logic
        "cap": "∩", "cup": "∪", "bigcap": "⋂", "bigcup": "⋃",
        "subset": "⊂", "subseteq": "⊆", "nsubseteq": "⊈", "subsetneq": "⊊",
        "supset": "⊃", "supseteq": "⊇", "nsupseteq": "⊉",
        "in": "∈", "notin": "∉", "ni": "∋",
        "emptyset": "∅", "varnothing": "∅", "setminus": "∖",
        "forall": "∀", "exists": "∃", "nexists": "∄",
        "neg": "¬", "lnot": "¬", "land": "∧", "wedge": "∧",
        "lor": "∨", "vee": "∨", "top": "⊤", "bot": "⊥",
        "therefore": "∴", "because": "∵", "vdash": "⊢", "models": "⊨",
        // Relations & comparisons
        "le": "≤", "leq": "≤", "leqslant": "≤",
        "ge": "≥", "geq": "≥", "geqslant": "≥",
        "ne": "≠", "neq": "≠", "approx": "≈", "equiv": "≡",
        "cong": "≅", "sim": "∼", "simeq": "≃", "propto": "∝",
        "ll": "≪", "gg": "≫", "prec": "≺", "succ": "≻",
        "preceq": "≼", "succeq": "≽", "perp": "⊥", "parallel": "∥",
        "mid": "∣", "nmid": "∤", "asymp": "≍", "doteq": "≐",
        // Arithmetic & binary operators
        "times": "×", "cdot": "·", "cdots": "⋯", "ldots": "…",
        "dots": "…", "vdots": "⋮", "ddots": "⋱",
        "pm": "±", "mp": "∓", "div": "÷", "ast": "∗",
        "star": "⋆", "circ": "∘", "bullet": "•",
        "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "oslash": "⊘", "odot": "⊙",
        "bigoplus": "⨁", "bigotimes": "⨂",
        // Calculus, big ops & constants
        "infty": "∞", "partial": "∂", "nabla": "∇",
        "sum": "∑", "prod": "∏", "coprod": "∐",
        "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ",
        "aleph": "ℵ", "wp": "℘", "prime": "′", "degree": "°",
        // Arrows
        "to": "→", "rightarrow": "→", "longrightarrow": "⟶",
        "leftarrow": "←", "longleftarrow": "⟵",
        "leftrightarrow": "↔", "longleftrightarrow": "⟷",
        "Rightarrow": "⇒", "Longrightarrow": "⟹", "implies": "⇒",
        "Leftarrow": "⇐", "Longleftarrow": "⟸",
        "Leftrightarrow": "⇔", "Longleftrightarrow": "⟺", "iff": "⇔",
        "mapsto": "↦", "longmapsto": "⟼",
        "uparrow": "↑", "downarrow": "↓", "updownarrow": "↕",
        "nearrow": "↗", "searrow": "↘", "swarrow": "↙", "nwarrow": "↖",
        "hookrightarrow": "↪", "hookleftarrow": "↩",
        // Delimiters & norms
        "Vert": "‖", "lVert": "‖", "rVert": "‖",
        "vert": "|", "lvert": "|", "rvert": "|",
        "langle": "⟨", "rangle": "⟩",
        "lfloor": "⌊", "rfloor": "⌋",
        "lceil": "⌈", "rceil": "⌉",
        "lbrace": "{", "rbrace": "}",
        // Geometry & misc
        "angle": "∠", "triangle": "△", "square": "□", "blacksquare": "■",
        "diamond": "◇", "dagger": "†", "ddagger": "‡", "colon": ":",
        "checkmark": "✓"
    ]
}
