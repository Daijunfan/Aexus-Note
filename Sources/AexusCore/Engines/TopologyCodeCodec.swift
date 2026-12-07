import Foundation

// MARK: - Diagnostics & Parse Output

public struct TopologyCodeDiagnostic: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let line: Int
    public let message: String

    public init(line: Int, message: String) {
        self.id = "\(line):\(message)"
        self.line = line
        self.message = message
    }
}

public struct TopologyCodeError: Error, Equatable, Hashable, Sendable {
    public let diagnostics: [TopologyCodeDiagnostic]

    public init(_ diagnostics: [TopologyCodeDiagnostic]) {
        self.diagnostics = diagnostics
    }
}

public struct TopologyCodeParseResult: Equatable, Sendable {
    public var title: String?
    public var nodes: [TopologyNode]
    public var edges: [TopologyEdge]
    /// Node IDs that requested `[map-note]` and need a freshly created decoupled note if none exists yet.
    public var nodeIdsNeedingDetachedNote: [UUID]

    public init(
        title: String? = nil,
        nodes: [TopologyNode],
        edges: [TopologyEdge],
        nodeIdsNeedingDetachedNote: [UUID] = []
    ) {
        self.title = title
        self.nodes = nodes
        self.edges = edges
        self.nodeIdsNeedingDetachedNote = nodeIdsNeedingDetachedNote
    }
}

// MARK: - Bidirectional Topology Code Codec & Auto-Layout

/// Human-readable, reusable bidirectional Topology Code exporter & parser.
///
/// Format example:
/// ```
/// map "System Architecture"
///
/// node n1 "API Gateway" @ (140, 180)
/// node n2 "Auth Service" @ (420, 100) [note: "Auth Spec"]
/// node n3 "Local Notes" @ (420, 260) [map-note]
/// node n4 "Database" @ (700, 180) [color: #34C759]
///
/// n1 -> n2 : "JWT"
/// n1 -> n3
/// n2 -> n4 : "SQL"
/// n3 -> n4
/// ```
///
/// Also accepts minimal hand-written topology code without coordinates or `node` declarations:
/// ```
/// A["Frontend"] -> B["Backend"] : "REST"
/// B -> C["Database"]
/// ```
public enum TopologyCodeCodec {

    // MARK: - Export

    public static func exportCode(
        map: TopologyMapDocument,
        noteTitleResolver: ((UUID) -> String?)? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("map \"\(escape(map.title))\"")

        if !map.nodes.isEmpty {
            lines.append("")
            var codeById: [UUID: String] = [:]
            var usedCodes: Set<String> = []
            for (idx, node) in map.nodes.enumerated() {
                var code = sanitizeIdentifier(node.code)
                if code.isEmpty || usedCodes.contains(code) {
                    var candidateIndex = idx + 1
                    repeat {
                        code = "n\(candidateIndex)"
                        candidateIndex += 1
                    } while usedCodes.contains(code)
                }
                usedCodes.insert(code)
                codeById[node.id] = code

                var parts: [String] = []
                parts.append("node \(code) \"\(escape(node.title))\"")
                parts.append("@ (\(Int(node.x.rounded())), \(Int(node.y.rounded())))")

                var attrs: [String] = []
                if let hex = node.colorHex?.trimmingCharacters(in: .whitespacesAndNewlines), !hex.isEmpty {
                    attrs.append("color: \(hex)")
                }
                switch node.noteBinding {
                case .none:
                    break
                case .linkedNote(let noteId):
                    if let title = noteTitleResolver?(noteId)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                        attrs.append("note: \"\(escape(title))\"")
                    } else {
                        attrs.append("note-id: \(noteId.uuidString)")
                    }
                case .detachedMapNote:
                    attrs.append("map-note")
                }

                if !attrs.isEmpty {
                    parts.append("[\(attrs.joined(separator: ", "))]")
                }
                lines.append(parts.joined(separator: " "))
            }

            if !map.edges.isEmpty {
                lines.append("")
                for edge in map.edges {
                    guard let src = codeById[edge.sourceNodeId],
                          let dst = codeById[edge.targetNodeId] else { continue }
                    let connector: String
                    switch (edge.style, edge.arrowStyle) {
                    case (.solid, .directed): connector = "->"
                    case (.solid, .bidirectional): connector = "<->"
                    case (.solid, .undirected): connector = "--"
                    case (.dashed, .directed): connector = "-.->"
                    case (.dashed, .bidirectional): connector = "<-.->"
                    case (.dashed, .undirected): connector = "-.-"
                    }
                    let trimmedLabel = edge.label.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedLabel.isEmpty {
                        lines.append("\(src) \(connector) \(dst)")
                    } else {
                        lines.append("\(src) \(connector) \(dst) : \"\(escape(trimmedLabel))\"")
                    }
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Parse & Render

    public static func parseCode(
        _ rawCode: String,
        existingMap: TopologyMapDocument? = nil,
        noteResolverByTitle: ((String) -> UUID?)? = nil
    ) -> Result<TopologyCodeParseResult, TopologyCodeError> {
        let rawLines = rawCode.components(separatedBy: .newlines)

        var mapTitle: String? = nil
        var diagnostics: [TopologyCodeDiagnostic] = []

        struct ParsedNodeDraft {
            var code: String
            var title: String
            var x: Double?
            var y: Double?
            var colorHex: String?
            var explicitLinkedNoteId: UUID?
            var explicitLinkedNoteTitle: String?
            var requestsDetachedNote: Bool = false
        }

        struct ParsedEdgeDraft {
            var sourceCode: String
            var targetCode: String
            var label: String
            var style: TopologyEdgeStyle = .solid
            var arrowStyle: TopologyEdgeArrowStyle = .directed
        }

        var nodeOrder: [String] = []
        var nodesByCode: [String: ParsedNodeDraft] = [:]
        var edges: [ParsedEdgeDraft] = []

        func ensureNode(code: String, inlineTitle: String?) {
            if var existing = nodesByCode[code] {
                if let inlineTitle, !inlineTitle.isEmpty, existing.title == existing.code {
                    existing.title = inlineTitle
                    nodesByCode[code] = existing
                }
            } else {
                nodeOrder.append(code)
                nodesByCode[code] = ParsedNodeDraft(
                    code: code,
                    title: (inlineTitle?.isEmpty == false ? inlineTitle! : code)
                )
            }
        }

        for (zeroIndex, rawLine) in rawLines.enumerated() {
            let lineNo = zeroIndex + 1
            let trimmed = stripTrailingComment(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // Skip optional Mermaid header lines like `graph LR` / `flowchart TD`
            let lower = trimmed.lowercased()
            if lower.hasPrefix("graph ") || lower.hasPrefix("flowchart ") {
                continue
            }

            // 1. map "Title"
            if lower.hasPrefix("map ") || lower == "map" {
                let rest = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if let quoted = extractFirstQuotedString(rest) {
                    mapTitle = quoted
                } else if !rest.isEmpty {
                    mapTitle = rest
                }
                continue
            }

            // 2. node <id> ["Title"] [@ (x, y)] [[attrs]]
            if lower.hasPrefix("node ") {
                let rest = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                guard let parsed = parseNodeDeclaration(rest) else {
                    diagnostics.append(TopologyCodeDiagnostic(
                        line: lineNo,
                        message: L10n.t("无法解析节点声明：\(trimmed)", "Invalid node declaration: \(trimmed)")
                    ))
                    continue
                }
                if nodesByCode[parsed.code] == nil {
                    nodeOrder.append(parsed.code)
                }
                nodesByCode[parsed.code] = ParsedNodeDraft(
                    code: parsed.code,
                    title: parsed.title,
                    x: parsed.x,
                    y: parsed.y,
                    colorHex: parsed.colorHex,
                    explicitLinkedNoteId: parsed.linkedNoteId,
                    explicitLinkedNoteTitle: parsed.linkedNoteTitle,
                    requestsDetachedNote: parsed.requestsDetachedNote
                )
                continue
            }

            // 3. Edge: <src> (-> | --> | <-> | -- | -.-> | <-.-> | -.-) <dst> [: "label"]
            let connectors: [(token: String, style: TopologyEdgeStyle, arrow: TopologyEdgeArrowStyle)] = [
                ("<-.->", .dashed, .bidirectional),
                ("-.->", .dashed, .directed),
                ("-.-", .dashed, .undirected),
                ("<->", .solid, .bidirectional),
                ("-->", .solid, .directed),
                ("->", .solid, .directed),
                ("--", .solid, .undirected)
            ]
            if let matched = connectors.compactMap({ item -> (Range<String.Index>, TopologyEdgeStyle, TopologyEdgeArrowStyle)? in
                guard let r = trimmed.range(of: item.token) else { return nil }
                return (r, item.style, item.arrow)
            }).first {
                let (arrowRange, edgeStyle, edgeArrow) = matched
                let leftRaw = String(trimmed[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rightAndLabel = String(trimmed[arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)

                let (rightRaw, edgeLabel) = splitEdgeTargetAndLabel(rightAndLabel)
                guard let (srcCode, srcTitle) = parseEndpointToken(leftRaw),
                      let (dstCode, dstTitle) = parseEndpointToken(rightRaw) else {
                    diagnostics.append(TopologyCodeDiagnostic(
                        line: lineNo,
                        message: L10n.t("无法解析连线语法：\(trimmed)", "Invalid edge syntax: \(trimmed)")
                    ))
                    continue
                }
                ensureNode(code: srcCode, inlineTitle: srcTitle)
                ensureNode(code: dstCode, inlineTitle: dstTitle)
                edges.append(ParsedEdgeDraft(
                    sourceCode: srcCode,
                    targetCode: dstCode,
                    label: edgeLabel,
                    style: edgeStyle,
                    arrowStyle: edgeArrow
                ))
                continue
            }

            diagnostics.append(TopologyCodeDiagnostic(
                line: lineNo,
                message: L10n.t("无法识别的语句：\(trimmed)", "Unrecognized statement: \(trimmed)")
            ))
        }

        if !diagnostics.isEmpty {
            return .failure(TopologyCodeError(diagnostics))
        }

        if nodeOrder.isEmpty {
            return .failure(TopologyCodeError([TopologyCodeDiagnostic(
                line: 1,
                message: L10n.t("代码中未包含任何节点，请输入至少一个节点或连线（例如 A -> B）。", "No nodes found in code. Add at least one node or edge (e.g. A -> B).")
            )]))
        }

        // Match existing nodes by code to preserve UUIDs and note bindings
        let existingByCode: [String: TopologyNode] = Dictionary(
            uniqueKeysWithValues: (existingMap?.nodes ?? []).map { ($0.code.lowercased(), $0) }
        )

        var resolvedNodes: [TopologyNode] = []
        var nodeIdByCode: [String: UUID] = [:]
        var missingCoordinatesIndices: [Int] = []
        var nodeIdsNeedingDetachedNote: [UUID] = []

        for code in nodeOrder {
            guard let draft = nodesByCode[code] else { continue }
            let existing = existingByCode[code.lowercased()]
            let nodeId = existing?.id ?? UUID()
            nodeIdByCode[code] = nodeId

            let binding: TopologyNodeNoteBinding
            if let explicitId = draft.explicitLinkedNoteId {
                binding = .linkedNote(noteId: explicitId)
            } else if let noteTitle = draft.explicitLinkedNoteTitle {
                if let resolvedId = noteResolverByTitle?(noteTitle) {
                    binding = .linkedNote(noteId: resolvedId)
                } else if let existingBinding = existing?.noteBinding, existingBinding.linkedNoteId != nil {
                    binding = existingBinding
                } else {
                    binding = .none
                }
            } else if draft.requestsDetachedNote {
                if let existingDetached = existing?.noteBinding.detachedMapNoteId {
                    binding = .detachedMapNote(mapNoteId: existingDetached)
                } else {
                    binding = .none
                    nodeIdsNeedingDetachedNote.append(nodeId)
                }
            } else {
                // Preserve existing binding if the user didn't overwrite it with another binding directive
                binding = existing?.noteBinding ?? .none
            }

            let hasCoords = draft.x != nil && draft.y != nil
            if !hasCoords {
                missingCoordinatesIndices.append(resolvedNodes.count)
            }

            resolvedNodes.append(TopologyNode(
                id: nodeId,
                code: draft.code,
                title: draft.title,
                x: draft.x ?? 0,
                y: draft.y ?? 0,
                colorHex: draft.colorHex ?? existing?.colorHex,
                noteBinding: binding
            ))
        }

        var resolvedEdges: [TopologyEdge] = []
        var seenPairs: Set<String> = []
        for edgeDraft in edges {
            guard let srcId = nodeIdByCode[edgeDraft.sourceCode],
                  let dstId = nodeIdByCode[edgeDraft.targetCode],
                  srcId != dstId else { continue }
            let dedupKey = "\(srcId.uuidString)->\(dstId.uuidString):\(edgeDraft.label)"
            if seenPairs.insert(dedupKey).inserted {
                resolvedEdges.append(TopologyEdge(
                    id: UUID(),
                    sourceNodeId: srcId,
                    targetNodeId: dstId,
                    label: edgeDraft.label,
                    style: edgeDraft.style,
                    arrowStyle: edgeDraft.arrowStyle
                ))
            }
        }

        // Auto-layout any nodes that didn't specify explicit coordinates
        if !missingCoordinatesIndices.isEmpty {
            applyAutoLayout(nodes: &resolvedNodes, edges: resolvedEdges, onlyIndices: missingCoordinatesIndices.count == resolvedNodes.count ? nil : Set(missingCoordinatesIndices))
        }

        return .success(TopologyCodeParseResult(
            title: mapTitle,
            nodes: resolvedNodes,
            edges: resolvedEdges,
            nodeIdsNeedingDetachedNote: nodeIdsNeedingDetachedNote
        ))
    }

    // MARK: - Clean Layered Auto-Layout

    /// Deterministic left-to-right hierarchical DAG layout (gracefully handles cycles and disconnected components).
    public static func applyAutoLayout(
        nodes: inout [TopologyNode],
        edges: [TopologyEdge],
        onlyIndices: Set<Int>? = nil
    ) {
        guard !nodes.isEmpty else { return }

        var indexById: [UUID: Int] = [:]
        for (i, n) in nodes.enumerated() {
            indexById[n.id] = i
        }

        var outgoing: [Int: [Int]] = [:]
        var inDegree: [Int] = Array(repeating: 0, count: nodes.count)
        for edge in edges {
            guard let s = indexById[edge.sourceNodeId],
                  let t = indexById[edge.targetNodeId],
                  s != t else { continue }
            outgoing[s, default: []].append(t)
            inDegree[t] += 1
        }

        var layer: [Int] = Array(repeating: 0, count: nodes.count)
        var queue: [Int] = (0..<nodes.count).filter { inDegree[$0] == 0 }
        var visited = Set<Int>()
        if queue.isEmpty {
            queue.append(0)
        }

        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            visited.insert(u)
            for v in outgoing[u] ?? [] {
                if !visited.contains(v) {
                    layer[v] = max(layer[v], layer[u] + 1)
                }
                inDegree[v] -= 1
                if inDegree[v] == 0 {
                    queue.append(v)
                }
            }
        }

        // Handle any remaining nodes in cycles
        for i in 0..<nodes.count where !visited.contains(i) {
            layer[i] = max(layer[i], 0)
        }

        var columns: [Int: [Int]] = [:]
        for i in 0..<nodes.count {
            columns[layer[i], default: []].append(i)
        }

        let sortedCols = columns.keys.sorted()
        let colSpacing: Double = 260
        let rowSpacing: Double = 112
        let startX: Double = 160
        let centerY: Double = 260

        for col in sortedCols {
            let rowIndices = columns[col] ?? []
            let totalHeight = Double(max(0, rowIndices.count - 1)) * rowSpacing
            let topY = centerY - totalHeight / 2.0
            for (rowPos, nodeIdx) in rowIndices.enumerated() {
                if let onlyIndices, !onlyIndices.contains(nodeIdx) {
                    continue
                }
                nodes[nodeIdx].x = startX + Double(col) * colSpacing
                nodes[nodeIdx].y = topY + Double(rowPos) * rowSpacing
            }
        }
    }

    // MARK: - Parsing Helpers

    private struct NodeDeclParsed {
        let code: String
        let title: String
        let x: Double?
        let y: Double?
        let colorHex: String?
        let linkedNoteId: UUID?
        let linkedNoteTitle: String?
        let requestsDetachedNote: Bool
    }

    private static func parseNodeDeclaration(_ input: String) -> NodeDeclParsed? {
        var cursor = input.startIndex
        skipSpaces(input, &cursor)
        guard let code = readIdentifier(input, &cursor), !code.isEmpty else { return nil }
        skipSpaces(input, &cursor)

        var title = code
        if cursor < input.endIndex && input[cursor] == "\"" {
            if let q = readQuotedString(input, &cursor) {
                title = q
            }
        }
        skipSpaces(input, &cursor)

        var x: Double? = nil
        var y: Double? = nil
        var colorHex: String? = nil
        var linkedNoteId: UUID? = nil
        var linkedNoteTitle: String? = nil
        var requestsDetachedNote = false

        while cursor < input.endIndex {
            skipSpaces(input, &cursor)
            guard cursor < input.endIndex else { break }

            if input[cursor] == "@" {
                cursor = input.index(after: cursor)
                skipSpaces(input, &cursor)
                if cursor < input.endIndex && input[cursor] == "(" {
                    cursor = input.index(after: cursor)
                    if let closeParen = input[cursor...].firstIndex(of: ")") {
                        let coordBody = String(input[cursor..<closeParen])
                        let parts = coordBody.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.count == 2, let px = Double(parts[0]), let py = Double(parts[1]) {
                            x = px
                            y = py
                        }
                        cursor = input.index(after: closeParen)
                        continue
                    }
                }
                break
            }

            if input[cursor] == "[" {
                cursor = input.index(after: cursor)
                if let closeBracket = findMatchingBracket(in: input, from: cursor) {
                    let attrBody = String(input[cursor..<closeBracket])
                    let items = splitOutsideQuotes(attrBody, separator: ",")
                    for rawItem in items {
                        let item = rawItem.trimmingCharacters(in: .whitespaces)
                        if item.isEmpty { continue }
                        let lower = item.lowercased()
                        if lower == "map-note" || lower.hasPrefix("map-note:") {
                            requestsDetachedNote = true
                        } else if let colon = item.firstIndex(of: ":") {
                            let key = item[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            let val = item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            let unquoted = extractFirstQuotedString(val) ?? val
                            switch key {
                            case "color":
                                colorHex = unquoted
                            case "note":
                                linkedNoteTitle = unquoted
                            case "note-id":
                                linkedNoteId = UUID(uuidString: unquoted)
                            default:
                                break
                            }
                        }
                    }
                    cursor = input.index(after: closeBracket)
                    continue
                }
                break
            }

            break
        }

        return NodeDeclParsed(
            code: code,
            title: title,
            x: x,
            y: y,
            colorHex: colorHex,
            linkedNoteId: linkedNoteId,
            linkedNoteTitle: linkedNoteTitle,
            requestsDetachedNote: requestsDetachedNote
        )
    }

    private static func parseEndpointToken(_ raw: String) -> (String, String?)? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        if let openBracket = s.firstIndex(of: "["), s.hasSuffix("]") {
            let code = sanitizeIdentifier(String(s[..<openBracket]))
            let inside = String(s[s.index(after: openBracket)..<s.index(before: s.endIndex)]).trimmingCharacters(in: .whitespaces)
            let label = extractFirstQuotedString(inside) ?? inside
            guard !code.isEmpty else { return nil }
            return (code, label)
        }
        let code = sanitizeIdentifier(s)
        guard !code.isEmpty else { return nil }
        return (code, nil)
    }

    private static func splitEdgeTargetAndLabel(_ raw: String) -> (String, String) {
        var inQuotes = false
        var escaped = false
        var bracketDepth = 0
        for idx in raw.indices {
            let ch = raw[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inQuotes {
                escaped = true
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if !inQuotes {
                if ch == "[" { bracketDepth += 1 }
                else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
                else if ch == ":" && bracketDepth == 0 {
                    let target = String(raw[..<idx]).trimmingCharacters(in: .whitespaces)
                    let labelRaw = String(raw[raw.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    let label = extractFirstQuotedString(labelRaw) ?? labelRaw
                    return (target, label)
                }
            }
        }
        return (raw, "")
    }

    private static func stripTrailingComment(_ line: String) -> String {
        var inQuotes = false
        var escaped = false
        var bracketDepth = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if escaped {
                escaped = false
                idx = line.index(after: idx)
                continue
            }
            if ch == "\\" && inQuotes {
                escaped = true
                idx = line.index(after: idx)
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                idx = line.index(after: idx)
                continue
            }
            if !inQuotes {
                if ch == "[" {
                    bracketDepth += 1
                } else if ch == "]" {
                    bracketDepth = max(0, bracketDepth - 1)
                } else if ch == "/" {
                    let next = line.index(after: idx)
                    if next < line.endIndex && line[next] == "/" {
                        return String(line[..<idx])
                    }
                } else if ch == "#" && bracketDepth == 0 {
                    // Only treat '#' as comment outside [...] when preceded by whitespace or at start (so hex colors like #007AFF stay intact)
                    if idx == line.startIndex || line[line.index(before: idx)].isWhitespace {
                        return String(line[..<idx])
                    }
                }
            }
            idx = line.index(after: idx)
        }
        return line
    }

    private static func sanitizeIdentifier(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = trimmed.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
        return String(String.UnicodeScalarView(allowed))
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func skipSpaces(_ s: String, _ idx: inout String.Index) {
        while idx < s.endIndex && s[idx].isWhitespace {
            idx = s.index(after: idx)
        }
    }

    private static func readIdentifier(_ s: String, _ idx: inout String.Index) -> String? {
        let start = idx
        while idx < s.endIndex {
            let ch = s[idx]
            if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" {
                idx = s.index(after: idx)
            } else {
                break
            }
        }
        return start == idx ? nil : String(s[start..<idx])
    }

    private static func readQuotedString(_ s: String, _ idx: inout String.Index) -> String? {
        guard idx < s.endIndex && s[idx] == "\"" else { return nil }
        idx = s.index(after: idx)
        var result = ""
        var escaped = false
        while idx < s.endIndex {
            let ch = s[idx]
            idx = s.index(after: idx)
            if escaped {
                result.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                return result
            } else {
                result.append(ch)
            }
        }
        return result
    }

    private static func extractFirstQuotedString(_ s: String) -> String? {
        guard let start = s.firstIndex(of: "\"") else { return nil }
        var cursor = start
        return readQuotedString(s, &cursor)
    }

    private static func findMatchingBracket(in s: String, from start: String.Index) -> String.Index? {
        var idx = start
        var inQuotes = false
        var escaped = false
        while idx < s.endIndex {
            let ch = s[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" && inQuotes {
                escaped = true
            } else if ch == "\"" {
                inQuotes.toggle()
            } else if !inQuotes && ch == "]" {
                return idx
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func splitOutsideQuotes(_ s: String, separator: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var escaped = false
        for ch in s {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" && inQuotes {
                current.append(ch)
                escaped = true
            } else if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if !inQuotes && ch == separator {
                result.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }
}
