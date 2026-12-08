import Foundation
import CoreGraphics

// MARK: - Unified Bidirectional Canvas DSL Engine

public enum AexusCanvasDSL {
    // MARK: - 1. Parser

    public static func parse(_ text: String) -> Result<CanvasDSLDocument, [CanvasDSLDiagnostic]> {
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var diagnostics: [CanvasDSLDiagnostic] = []
        var sawHeaderMagic = false, implicitPageUsed = false
        var parsedKind: CanvasDSLKind?, direction: CanvasDSLDirection?, lastMindMapNodeId: String?
        var structure: MindMapStructure = .mindMap
        var docTitle = "Untitled Canvas", themeId = "classicPaper", lineStyleRaw = "tapered", branchColorModeRaw = "rainbow", numberingStyleRaw = "none"
        var currentPageId = "page-1"

        var nodes: [CanvasDSLNode] = [], groups: [CanvasDSLGroup] = [], edges: [CanvasDSLEdge] = []
        var boundaries: [CanvasDSLBoundary] = [], summaries: [CanvasDSLSummary] = [], pages: [DrawioPageSummary] = []

        var seenNodeOrGroupIds: [String: Int] = [:]
        var seenEdgeIds = Set<String>(), seenBoundaryIds = Set<String>(), seenSummaryIds = Set<String>(), seenPageIds = Set<String>()
        var autoNodeCounter = 0, autoEdgeCounter = 0

        var edgeRefs: [(line: Int, col: Int, src: String, dst: String, pageId: String?)] = []
        var diagramCellsByPage: [String: Set<String>] = [:], vertexAliasesByPage: [String: Set<String>] = [:]
        var boundaryRefs: [(line: Int, col: Int, rootId: String, nodeIds: [String])] = []
        var summaryRefs: [(line: Int, col: Int, parentId: String, nodeIds: [String])] = []
        var indentStack: [(indent: Int, nodeId: String)] = []

        enum BlockScope { case page(id: String), group(id: String) }
        var blockStack: [(scope: BlockScope, openLine: Int, openCol: Int)] = []

        func addDiag(_ line: Int, _ col: Int, _ message: String, severity: CanvasDSLDiagnosticSeverity = .error) {
            diagnostics.append(CanvasDSLDiagnostic(line: line, column: col, severity: severity, message: message))
        }
        func registerDiagramCell(_ id: String, pageId: String, line: Int, col: Int) {
            if id.isEmpty || id == "0" || id == "1" || !diagramCellsByPage[pageId, default: []].insert(id).inserted {
                addDiag(line, col, "Invalid or duplicate Aexus Pad cell ID '\(id)' on page '\(pageId)'.")
            }
        }
        func nextNodeId() -> String {
            repeat { autoNodeCounter += 1 } while seenNodeOrGroupIds["n\(autoNodeCounter)"] != nil
            return "n\(autoNodeCounter)"
        }
        func nextEdgeId() -> String {
            repeat { autoEdgeCounter += 1 } while seenEdgeIds.contains("e\(autoEdgeCounter)")
            return "e\(autoEdgeCounter)"
        }
        func registerNodeOrGroupId(_ id: String, line: Int, col: Int) {
            if let firstLine = seenNodeOrGroupIds[id] {
                addDiag(line, col, "Duplicate identifier '\(id)' (already defined on line \(firstLine)).")
            } else { seenNodeOrGroupIds[id] = line }
        }
        func ensurePage(_ id: String, name: String) {
            if seenPageIds.insert(id).inserted { pages.append(DrawioPageSummary(id: id, name: name, index: pages.count)) }
        }
        func ensureImplicitPage() {
            if blockStack.isEmpty { implicitPageUsed = true; ensurePage("page-1", name: "Page-1") }
        }
        func currentGroupId() -> String? {
            for item in blockStack.reversed() { if case .group(let gid) = item.scope { return gid } }
            return nil
        }
        func activePageId() -> String {
            for item in blockStack.reversed() { if case .page(let pid) = item.scope { return pid } }
            return currentPageId
        }
        func runCollecting(_ body: () throws -> Void) {
            do { try body() } catch let d as CanvasDSLDiagnostic { diagnostics.append(d) } catch {}
        }

        for (zeroIdx, rawLine) in rawLines.enumerated() {
            let lineNo = zeroIdx + 1, expandedIndent = expandLeadingIndent(rawLine), trimmed = trim(rawLine), firstCol = expandedIndent + 1
            if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("%%") { continue }

            if !sawHeaderMagic {
                sawHeaderMagic = true
                if trimmed == "aexus-canvas v1" { continue }
                addDiag(lineNo, firstCol, "Expected 'aexus-canvas v1' header before '\(trimmed)'.")
            }

            if isHeaderKeyLine(trimmed) && blockStack.isEmpty && indentStack.isEmpty,
               let colonIdx = trimmed.firstIndex(of: ":") {
                let key = trim(trimmed[..<colonIdx]), rawVal = trim(trimmed[trimmed.index(after: colonIdx)...])
                runCollecting {
                    let val = try unquoteIfQuoted(rawVal, line: lineNo, col: firstCol)
                    switch key {
                    case "kind":
                        if let k = CanvasDSLKind(rawValue: val.lowercased()) { parsedKind = k }
                        else { addDiag(lineNo, firstCol, "Invalid kind '\(val)'. Expected 'mindmap' or 'diagram'.") }
                    case "title": docTitle = val.isEmpty ? "Untitled Canvas" : val
                    case "direction":
                        if let d = CanvasDSLDirection(rawValue: val.uppercased()) { direction = d }
                        else { addDiag(lineNo, firstCol, "Invalid direction '\(val)'. Expected LR, TB, RL, or BT.") }
                    case "structure": structure = MindMapStructure.fromRaw(val)
                    case "theme": if !val.isEmpty { themeId = val }
                    case "lineStyle": if !val.isEmpty { lineStyleRaw = val }
                    case "branchColor": if !val.isEmpty { branchColorModeRaw = val }
                    case "numbering": if !val.isEmpty { numberingStyleRaw = val }
                    default: addDiag(lineNo, firstCol, "Unknown header key '\(key)'.", severity: .warning)
                    }
                }
                continue
            }

            guard let activeKind = parsedKind else {
                addDiag(lineNo, firstCol, "Missing 'kind: mindmap | diagram' header before body statement.")
                parsedKind = (trimmed.hasPrefix("-") || trimmed.hasPrefix("floating ")) ? .mindmap : .diagram
                continue
            }

            if trimmed == "}" {
                if blockStack.isEmpty { addDiag(lineNo, firstCol, "Unexpected closing brace '}' with no matching opening block.") }
                else { _ = blockStack.removeLast() }
                continue
            }

            switch activeKind {
            case .mindmap:
                if trimmed.hasPrefix(">>") {
                    guard let targetId = lastMindMapNodeId, let idx = nodes.firstIndex(where: { $0.id == targetId }) else {
                        addDiag(lineNo, firstCol, "Quote line '>>' must follow a topic node."); continue
                    }
                    runCollecting {
                        let (bodyText, attrString) = try splitTrailingAttributes(trim(trimmed.dropFirst(2)), line: lineNo, col: firstCol)
                        nodes[idx].quoteText = try unquoteIfQuoted(bodyText, line: lineNo, col: firstCol)
                        if let attrString {
                            let attrs = try parseAttributes(attrString, line: lineNo, col: firstCol)
                            if let pageVal = attrs["page"].flatMap(Int.init) { nodes[idx].sourcePageIndex = max(0, pageVal) }
                        }
                    }
                } else if trimmed.hasPrefix(">") {
                    guard let targetId = lastMindMapNodeId, let idx = nodes.firstIndex(where: { $0.id == targetId }) else {
                        addDiag(lineNo, firstCol, "Note line '>' must follow a topic node."); continue
                    }
                    let noteLine = trim(trimmed.dropFirst(1))
                    nodes[idx].noteText = nodes[idx].noteText.isEmpty ? noteLine : nodes[idx].noteText + "\n" + noteLine
                } else if trimmed.hasPrefix("- ") || trimmed == "-" {
                    runCollecting {
                        let parsed = try parseTopicTitleAndAttrs(
                            trim(trimmed.dropFirst(1)), allowEmptyTitle: false, rejectTrailingAfterQuote: true, line: lineNo, col: firstCol
                        )
                        let parentId: String?
                        if indentStack.isEmpty {
                            guard expandedIndent == 0 else {
                                throw diag(lineNo, firstCol, "Root topic must start at column 1 without leading indentation.")
                            }
                            parentId = nil
                        } else if let top = indentStack.last, expandedIndent > top.indent {
                            parentId = top.nodeId
                        } else {
                            guard indentStack.contains(where: { $0.indent == expandedIndent }) else {
                                throw diag(lineNo, firstCol, "Inconsistent indentation at column \(firstCol): does not match any active sibling indentation level.")
                            }
                            while let last = indentStack.last, last.indent >= expandedIndent { indentStack.removeLast() }
                            if let parent = indentStack.last { parentId = parent.nodeId }
                            else if expandedIndent == 0 { parentId = nil }
                            else { throw diag(lineNo, firstCol, "Inconsistent indentation at column \(firstCol).") }
                        }
                        let nodeId = parsed.attrs["id"].flatMap { trim($0).isEmpty ? nil : $0 } ?? nextNodeId()
                        registerNodeOrGroupId(nodeId, line: lineNo, col: firstCol)
                        nodes.append(buildNode(id: nodeId, parentId: parentId, title: parsed.title, isFloating: false, pageId: nil, attrs: parsed.attrs, labels: parsed.labels))
                        indentStack.append((indent: expandedIndent, nodeId: nodeId))
                        lastMindMapNodeId = nodeId
                    }
                } else if trimmed.hasPrefix("floating ") {
                    runCollecting {
                        let parsed = try parseTopicTitleAndAttrs(
                            trim(trimmed.dropFirst("floating ".count)), allowEmptyTitle: true, rejectTrailingAfterQuote: false, line: lineNo, col: firstCol
                        )
                        let nodeId = parsed.attrs["id"].flatMap { trim($0).isEmpty ? nil : $0 } ?? nextNodeId()
                        registerNodeOrGroupId(nodeId, line: lineNo, col: firstCol)
                        var node = buildNode(
                            id: nodeId, parentId: nil, title: parsed.title.isEmpty ? "Floating Topic" : parsed.title,
                            isFloating: true, pageId: nil, attrs: parsed.attrs, labels: parsed.labels
                        )
                        if node.frame == nil { node.frame = CanvasDSLRect(x: 280, y: -140, width: 160, height: 48) }
                        nodes.append(node)
                        indentStack = [(indent: expandedIndent, nodeId: nodeId)]
                        lastMindMapNodeId = nodeId
                    }
                } else if trimmed.hasPrefix("boundary ") {
                    runCollecting {
                        let parsed = try parseBoundaryLine(trimmed, line: lineNo, col: firstCol)
                        if !seenBoundaryIds.insert(parsed.id).inserted { addDiag(lineNo, firstCol, "Duplicate boundary identifier '\(parsed.id)'.") }
                        else { boundaries.append(parsed); boundaryRefs.append((lineNo, firstCol, parsed.rootNodeId, parsed.nodeIds)) }
                    }
                    lastMindMapNodeId = nil
                } else if trimmed.hasPrefix("summary ") {
                    runCollecting {
                        let parsed = try parseSummaryLine(trimmed, line: lineNo, col: firstCol)
                        if !seenSummaryIds.insert(parsed.id).inserted { addDiag(lineNo, firstCol, "Duplicate summary identifier '\(parsed.id)'.") }
                        else { summaries.append(parsed); summaryRefs.append((lineNo, firstCol, parsed.parentNodeId, parsed.targetNodeIds)) }
                    }
                    lastMindMapNodeId = nil
                } else if trimmed.hasPrefix("link ") {
                    runCollecting {
                        let edge = try parseEdgeOrLinkLine(trimmed, keyword: "link", defaultId: nextEdgeId(), pageId: nil, line: lineNo, col: firstCol, isMindMapLink: true)
                        if !seenEdgeIds.insert(edge.id).inserted { addDiag(lineNo, firstCol, "Duplicate link identifier '\(edge.id)'.") }
                        else { edges.append(edge); edgeRefs.append((lineNo, firstCol, edge.sourceId, edge.targetId, nil)) }
                    }
                    lastMindMapNodeId = nil
                } else {
                    addDiag(lineNo, firstCol, "Unrecognized mindmap statement '\(trimmed)'.")
                }

            case .diagram:
                if trimmed.hasPrefix("page ") {
                    guard blockStack.isEmpty else { addDiag(lineNo, firstCol, "'page' blocks cannot be nested inside another block."); continue }
                    runCollecting {
                        let parsed = try parseContainerHeader(trimmed, keyword: "page", line: lineNo, col: firstCol)
                        guard parsed.hasOpeningBrace else { throw diag(lineNo, firstCol, "Expected '{' at end of 'page' declaration.") }
                        ensurePage(parsed.id, name: parsed.label)
                        currentPageId = parsed.id
                        blockStack.append((scope: .page(id: parsed.id), openLine: lineNo, openCol: firstCol))
                    }
                } else if trimmed.hasPrefix("group ") {
                    ensureImplicitPage()
                    runCollecting {
                        let parsed = try parseContainerHeader(trimmed, keyword: "group", line: lineNo, col: firstCol)
                        guard parsed.hasOpeningBrace else { throw diag(lineNo, firstCol, "Expected '{' at end of 'group' declaration.") }
                        let pid = activePageId()
                        registerNodeOrGroupId(parsed.id, line: lineNo, col: firstCol)
                        registerDiagramCell(parsed.attrs["cellId"] ?? parsed.id, pageId: pid, line: lineNo, col: firstCol)
                        vertexAliasesByPage[pid, default: []].insert(parsed.id)
                        groups.append(CanvasDSLGroup(
                            id: parsed.id, parentGroupId: currentGroupId(), label: parsed.label, frame: extractRect(from: parsed.attrs),
                            fillHex: parsed.attrs["fill"] ?? parsed.attrs["fillColor"], strokeHex: parsed.attrs["stroke"] ?? parsed.attrs["strokeColor"],
                            styleRaw: parsed.attrs["style"], pageId: pid, cellId: parsed.attrs["cellId"]
                        ))
                        blockStack.append((scope: .group(id: parsed.id), openLine: lineNo, openCol: firstCol))
                    }
                } else if trimmed.hasPrefix("node ") {
                    ensureImplicitPage()
                    runCollecting {
                        let parsed = try parseDiagramNodeLine(trimmed, line: lineNo, col: firstCol), pid = activePageId()
                        registerNodeOrGroupId(parsed.id, line: lineNo, col: firstCol)
                        registerDiagramCell(parsed.attrs["cellId"] ?? parsed.id, pageId: pid, line: lineNo, col: firstCol)
                        vertexAliasesByPage[pid, default: []].insert(parsed.id)
                        nodes.append(buildNode(id: parsed.id, parentId: currentGroupId(), title: parsed.label, isFloating: false, pageId: pid, attrs: parsed.attrs, labels: parsed.labels))
                    }
                } else if trimmed.hasPrefix("edge ") {
                    ensureImplicitPage()
                    runCollecting {
                        let pid = activePageId()
                        let edge = try parseEdgeOrLinkLine(trimmed, keyword: "edge", defaultId: nextEdgeId(), pageId: pid, line: lineNo, col: firstCol, isMindMapLink: false)
                        registerDiagramCell(edge.cellId ?? edge.id, pageId: pid, line: lineNo, col: firstCol)
                        if !seenEdgeIds.insert(edge.id).inserted { addDiag(lineNo, firstCol, "Duplicate edge identifier '\(edge.id)'.") }
                        else { edges.append(edge); edgeRefs.append((lineNo, firstCol, edge.sourceId, edge.targetId, edge.pageId)) }
                    }
                } else {
                    addDiag(lineNo, firstCol, "Unrecognized diagram statement '\(trimmed)'.")
                }
            }
        }

        if !sawHeaderMagic { addDiag(1, 1, "Missing required 'aexus-canvas v1' header.") }
        if parsedKind == nil { addDiag(1, 1, "Missing required 'kind: mindmap | diagram' header.") }
        for u in blockStack { addDiag(u.openLine, u.openCol, "Unclosed block '{' opened at line \(u.openLine):\(u.openCol).") }

        for ref in edgeRefs {
            let validSrc = ref.pageId.map { vertexAliasesByPage[$0]?.contains(ref.src) == true } ?? (seenNodeOrGroupIds[ref.src] != nil)
            let validDst = ref.pageId.map { vertexAliasesByPage[$0]?.contains(ref.dst) == true } ?? (seenNodeOrGroupIds[ref.dst] != nil)
            if !validSrc { addDiag(ref.line, ref.col, "Dangling edge/link source '\(ref.src)' does not match any declared node or group.") }
            if !validDst { addDiag(ref.line, ref.col, "Dangling edge/link target '\(ref.dst)' does not match any declared node or group.") }
        }
        for ref in boundaryRefs {
            if !ref.rootId.isEmpty && seenNodeOrGroupIds[ref.rootId] == nil { addDiag(ref.line, ref.col, "Boundary root node '\(ref.rootId)' does not exist.") }
            for nid in ref.nodeIds where seenNodeOrGroupIds[nid] == nil { addDiag(ref.line, ref.col, "Boundary references unknown node '\(nid)'.") }
        }
        for ref in summaryRefs {
            if !ref.parentId.isEmpty && seenNodeOrGroupIds[ref.parentId] == nil { addDiag(ref.line, ref.col, "Summary parent node '\(ref.parentId)' does not exist.") }
            for nid in ref.nodeIds where seenNodeOrGroupIds[nid] == nil { addDiag(ref.line, ref.col, "Summary references unknown target node '\(nid)'.") }
        }

        if diagnostics.contains(where: { $0.severity == .error }) { return .failure(diagnostics) }
        let finalKind = parsedKind ?? .diagram
        if finalKind == .mindmap && nodes.isEmpty { return .failure([diag(1, 1, "Mindmap document must contain at least one root topic.")]) }

        let nodeById = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let resolvedSummaries = summaries.map { s -> CanvasDSLSummary in
            var copy = s
            if copy.parentNodeId.isEmpty, let first = copy.targetNodeIds.first { copy.parentNodeId = nodeById[first]?.parentId ?? nodes.first?.id ?? "" }
            return copy
        }
        let resolvedBoundaries = boundaries.map { b -> CanvasDSLBoundary in
            var copy = b
            if copy.rootNodeId.isEmpty, let first = copy.nodeIds.first { copy.rootNodeId = first }
            return copy
        }
        let resolvedPages = pages.isEmpty ? [DrawioPageSummary(id: "page-1", name: implicitPageUsed ? "Page-1" : docTitle, index: 0)] : pages

        return .success(CanvasDSLDocument(
            version: 1, kind: finalKind, title: docTitle, direction: direction ?? .LR,
            structure: structure, themeId: themeId, lineStyleRaw: lineStyleRaw,
            branchColorModeRaw: branchColorModeRaw, numberingStyleRaw: numberingStyleRaw,
            nodes: buildTreeChildrenIfMindmap(kind: finalKind, flatNodes: nodes),
            groups: groups, edges: edges, boundaries: resolvedBoundaries, summaries: resolvedSummaries, pages: resolvedPages
        ))
    }

    // MARK: - Attribute & Line Parsing Helpers

    private static func trim<S: StringProtocol>(_ s: S) -> String { s.trimmingCharacters(in: .whitespaces) }

    private static func diag(_ line: Int, _ col: Int, _ message: String) -> CanvasDSLDiagnostic {
        CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: message)
    }

    private static func boolAttr(_ attrs: [String: String], _ key: String, default fallback: Bool = false) -> Bool {
        attrs[key].map { $0.lowercased() == "true" || $0 == "1" } ?? fallback
    }

    private static func expandLeadingIndent(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 } else if ch == "\t" { count += 2 } else { break }
        }
        return count
    }

    private static func isHeaderKeyLine(_ trimmed: String) -> Bool {
        ["kind:", "title:", "direction:", "structure:", "theme:", "lineStyle:", "branchColor:", "numbering:"].contains { trimmed.hasPrefix($0) }
    }

    private static func unquotePrefix(_ text: String, line: Int, col: Int) throws -> (value: String, remainder: String) {
        guard text.hasPrefix("\"") else { throw diag(line, col, "Expected opening quote '\"'.") }
        var out = "", escaping = false, idx = text.index(after: text.startIndex)
        while idx < text.endIndex {
            let ch = text[idx]
            if escaping {
                out.append(ch == "n" ? "\n" : ch == "t" ? "\t" : ch)
                escaping = false
            } else if ch == "\\" { escaping = true }
            else if ch == "\"" { return (out, String(text[text.index(after: idx)...])) }
            else { out.append(ch) }
            idx = text.index(after: idx)
        }
        throw diag(line, col, "Unclosed string literal starting at line \(line).")
    }

    private static func unquoteIfQuoted(_ raw: String, line: Int, col: Int) throws -> String {
        raw.hasPrefix("\"") ? try unquotePrefix(raw, line: line, col: col).value : raw
    }

    private static func splitTrailingAttributes(_ input: String, line: Int, col: Int) throws -> (head: String, attrString: String?) {
        let trimmed = trim(input)
        guard trimmed.hasSuffix("]") else { return (trimmed, nil) }
        var inQuotes = false, escaping = false, inWikiSpan = false, depth = 0
        var openBracketIdx: String.Index?, idx = trimmed.startIndex

        while idx < trimmed.endIndex {
            let ch = trimmed[idx], nextIdx = trimmed.index(after: idx)
            if inWikiSpan {
                if ch == "]", nextIdx < trimmed.endIndex, trimmed[nextIdx] == "]" { inWikiSpan = false; idx = trimmed.index(after: nextIdx); continue }
                idx = nextIdx; continue
            }
            if escaping { escaping = false }
            else if ch == "\\" && inQuotes { escaping = true }
            else if ch == "\"" { inQuotes.toggle() }
            else if !inQuotes {
                if depth > 0, ch == "[", nextIdx < trimmed.endIndex, trimmed[nextIdx] == "[" {
                    inWikiSpan = true; idx = trimmed.index(after: nextIdx); continue
                } else if ch == "[" {
                    if depth == 0 { openBracketIdx = idx }
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth < 0 { throw diag(line, col, "Unmatched ']' in attributes.") }
                }
            }
            idx = nextIdx
        }

        if inQuotes { throw diag(line, col, "Unclosed quote inside attribute list.") }
        if inWikiSpan { throw diag(line, col, "Unclosed '[[...]]' reference inside attribute list.") }
        guard depth == 0, let openIdx = openBracketIdx else { throw diag(line, col, "Unbalanced '[' / ']' in attribute list.") }
        return (trim(trimmed[..<openIdx]), trim(trimmed[trimmed.index(after: openIdx)..<trimmed.index(before: trimmed.endIndex)]))
    }

    private static func parseTopicTitleAndAttrs(
        _ rest: String, allowEmptyTitle: Bool, rejectTrailingAfterQuote: Bool, line: Int, col: Int
    ) throws -> (title: String, attrs: [String: String], labels: [String]) {
        let (titlePart, rawAttrString) = try splitTrailingAttributes(rest, line: line, col: col)
        let title: String, attrString: String?
        if titlePart.hasPrefix("\"") {
            let res = try unquotePrefix(titlePart, line: line, col: col)
            if rejectTrailingAfterQuote && !trim(res.remainder).isEmpty {
                throw diag(line, col, "Unexpected tokens '\(res.remainder)' after quoted topic title.")
            }
            title = res.value; attrString = rawAttrString
        } else if let rawAttr = rawAttrString, isLikelyBracketedTitleSuffix(rawAttr) {
            title = titlePart.isEmpty ? "[\(rawAttr)]" : "\(titlePart) [\(rawAttr)]"; attrString = nil
        } else {
            title = titlePart; attrString = rawAttrString
        }
        if !allowEmptyTitle && title.isEmpty { throw diag(line, col, "Topic title cannot be empty.") }
        let parsed = try attrString.map { try parseAttributesWithMultiValues($0, line: line, col: col) } ?? ([:], [])
        return (title, parsed.0, parsed.1)
    }

    private static func parseAttributes(_ raw: String, line: Int, col: Int) throws -> [String: String] {
        try parseAttributesWithMultiValues(raw, line: line, col: col).single
    }

    private static func parseAttributesWithMultiValues(
        _ raw: String, line: Int, col: Int
    ) throws -> (single: [String: String], tags: [String]) {
        var single: [String: String] = [:], tags: [String] = []
        for part in splitAttributeParts(raw, separator: ",") {
            let item = trim(part)
            guard !item.isEmpty else { continue }
            if item.contains("|") && !item.hasPrefix("style:") && !item.hasPrefix("style=") {
                let subParts = splitAttributeParts(item, separator: "|")
                if subParts.count > 1 {
                    for sub in subParts {
                        let kv = try parseSingleAttributePair(sub, line: line, col: col)
                        single[kv.key] = kv.value
                        if kv.key == "tag" || kv.key == "label" { tags.append(kv.value) }
                    }
                    continue
                }
            }
            let kv = try parseSingleAttributePair(item, line: line, col: col)
            if kv.key == "tag" || kv.key == "label" { tags.append(kv.value) }
            else if kv.key == "tags" || kv.key == "labels" { tags.append(contentsOf: kv.value.split(separator: ",").map { trim($0) }.filter { !$0.isEmpty }) }
            else { single[kv.key] = kv.value }
        }
        return (single, tags)
    }

    private static func parseSingleAttributePair(_ rawItem: String, line: Int, col: Int) throws -> (key: String, value: String) {
        let item = trim(rawItem)
        if item == "dashed" || item == "collapsed" || item == "milestone" { return (item, "true") }
        var sepIdx: String.Index?, inQuotes = false, escaping = false
        for i in item.indices {
            let ch = item[i]
            if escaping { escaping = false; continue }
            if ch == "\\" && inQuotes { escaping = true; continue }
            if ch == "\"" { inQuotes.toggle(); continue }
            if !inQuotes && (ch == ":" || ch == "=") { sepIdx = i; break }
        }
        guard let sepIdx else { throw diag(line, col, "Expected 'key:value' or 'key=value' attribute in '\(item)'.") }
        let key = trim(item[..<sepIdx])
        var rawVal = trim(item[item.index(after: sepIdx)...])
        if rawVal.hasPrefix("\"") { rawVal = try unquotePrefix(rawVal, line: line, col: col).value }
        else if rawVal.hasPrefix("[[") && rawVal.hasSuffix("]]") && rawVal.count >= 4 { rawVal = String(rawVal.dropFirst(2).dropLast(2)) }
        return (key, rawVal)
    }

    private static func splitAttributeParts(_ raw: String, separator: Character) -> [String] {
        guard raw.contains(separator) else { return raw.isEmpty ? [] : [raw] }
        var result: [String] = [], start = raw.startIndex, index = start
        var inQuotes = false, inWikiSpan = false, bracketDepth = 0

        while index < raw.endIndex {
            let ch = raw[index], next = raw.index(after: index)
            if inWikiSpan {
                if ch == "]", next < raw.endIndex, raw[next] == "]" { inWikiSpan = false; index = raw.index(after: next); continue }
            } else if inQuotes {
                if ch == "\\" && next < raw.endIndex { index = raw.index(after: next); continue }
                if ch == "\"" { inQuotes = false }
            } else if ch == "\"" { inQuotes = true }
            else if ch == "[" {
                if next < raw.endIndex, raw[next] == "[" { inWikiSpan = true; index = raw.index(after: next); continue }
                bracketDepth += 1
            } else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
            else if ch == separator && bracketDepth == 0 { result.append(String(raw[start..<index])); start = next }
            index = next
        }
        if start < raw.endIndex { result.append(String(raw[start...])) }
        return result
    }

    private static func parseContainerHeader(
        _ trimmed: String, keyword: String, line: Int, col: Int
    ) throws -> (id: String, label: String, attrs: [String: String], hasOpeningBrace: Bool) {
        var rest = trim(trimmed.dropFirst(keyword.count))
        let hasBrace = rest.hasSuffix("{")
        if hasBrace { rest = trim(rest.dropLast()) }

        let id: String, afterId: String
        if rest.hasPrefix("\"") {
            let prefix = try unquotePrefix(rest, line: line, col: col)
            id = prefix.value; afterId = trim(prefix.remainder)
        } else {
            guard let spaceIdx = rest.firstIndex(where: \.isWhitespace) else { throw diag(line, col, "Expected '\(keyword) <id> \"Label\" {'.") }
            id = String(rest[..<spaceIdx]); afterId = trim(rest[spaceIdx...])
        }

        let (labelHead, attrStr) = try splitTrailingAttributes(afterId, line: line, col: col)
        let label = try unquoteIfQuoted(labelHead, line: line, col: col)
        let attrs = try attrStr.map { try parseAttributes($0, line: line, col: col) } ?? [:]
        return (id, label.isEmpty ? id : label, attrs, hasBrace)
    }

    private static func parseDiagramNodeLine(
        _ trimmed: String, line: Int, col: Int
    ) throws -> (id: String, label: String, attrs: [String: String], labels: [String]) {
        let rest = trim(trimmed.dropFirst("node ".count))
        guard let spaceIdx = rest.firstIndex(where: \.isWhitespace) else { throw diag(line, col, "Expected 'node <id> \"Label\" [...]'.") }
        let id = trim(rest[..<spaceIdx])
        let (labelHead, attrStr) = try splitTrailingAttributes(trim(rest[spaceIdx...]), line: line, col: col)
        let label = try unquoteIfQuoted(labelHead, line: line, col: col)
        let parsed = try attrStr.map { try parseAttributesWithMultiValues($0, line: line, col: col) } ?? ([:], [])
        return (id, label.isEmpty ? id : label, parsed.0, parsed.1)
    }

    private static func parseEdgeOrLinkLine(
        _ trimmed: String, keyword: String, defaultId: String, pageId: String?,
        line: Int, col: Int, isMindMapLink: Bool
    ) throws -> CanvasDSLEdge {
        let (head, attrStr) = try splitTrailingAttributes(trim(trimmed.dropFirst(keyword.count)), line: line, col: col)
        guard let arrowRange = head.range(of: "->") else { throw diag(line, col, "Expected '->' in '\(keyword)' statement.") }
        let src = trim(head[..<arrowRange.lowerBound]), afterArrow = trim(head[arrowRange.upperBound...])

        let labelSeparator = isMindMapLink ? afterArrow.firstIndex(of: ":") : afterArrow.indices.first { index in
            guard afterArrow[index] == ":" else { return false }
            let next = afterArrow.index(after: index)
            return next == afterArrow.endIndex || afterArrow[next].isWhitespace || afterArrow[next] == "\""
                || (index != afterArrow.startIndex && afterArrow[afterArrow.index(before: index)].isWhitespace)
        }
        let dst: String, label: String
        if let sep = labelSeparator {
            dst = trim(afterArrow[..<sep])
            label = try unquoteIfQuoted(trim(afterArrow[afterArrow.index(after: sep)...]), line: line, col: col)
        } else { dst = afterArrow; label = "" }
        guard !src.isEmpty, !dst.isEmpty else { throw diag(line, col, "Both source and target identifiers are required for '\(keyword)'.") }

        let attrs = try attrStr.map { try parseAttributes($0, line: line, col: col) } ?? [:]
        return CanvasDSLEdge(
            id: attrs["id"].flatMap { $0.isEmpty ? nil : $0 } ?? defaultId,
            sourceId: src, targetId: dst, label: label,
            colorHex: attrs["color"] ?? attrs["stroke"],
            isDashed: boolAttr(attrs, "dashed", default: isMindMapLink),
            arrow: attrs["arrow"], bendX: attrs["bendX"].flatMap(Double.init), bendY: attrs["bendY"].flatMap(Double.init),
            styleRaw: attrs["style"], pageId: pageId, cellId: isMindMapLink ? nil : attrs["cellId"]
        )
    }

    private struct AnnotationFields {
        let id, title, parameters: String
        let nodeIds: [String]
        let attributes: [String: String]
    }

    private static func parseAnnotationFields(
        _ trimmed: String, keyword: String, expectedSyntax: String, line: Int, col: Int
    ) throws -> AnnotationFields {
        let rest = trim(trimmed.dropFirst(keyword.count + 1))
        guard let space = rest.firstIndex(where: \.isWhitespace) else { throw diag(line, col, "Expected '\(expectedSyntax)'.") }
        let id = trim(rest[..<space])
        var parameters = trim(rest[space...]), title = keyword.capitalized
        if parameters.hasPrefix("\"") {
            let result = try unquotePrefix(parameters, line: line, col: col)
            title = result.value; parameters = trim(result.remainder)
        }
        var nodeIds: [String] = [], trailing = parameters
        if let nodes = parameters.range(of: "nodes:[") {
            let tail = parameters[nodes.upperBound...]
            guard let end = tail.firstIndex(of: "]") else { throw diag(line, col, "Unclosed 'nodes:[...]' list in \(keyword).") }
            nodeIds = tail[..<end].split(separator: ",").map { trim($0) }.filter { !$0.isEmpty }
            trailing = trim(tail[tail.index(after: end)...])
        }
        var attributes: [String: String] = [:]
        if !trailing.isEmpty, let raw = try splitTrailingAttributes(trailing, line: line, col: col).attrString {
            attributes = try parseAttributes(raw, line: line, col: col)
        }
        return AnnotationFields(id: id, title: title, parameters: parameters, nodeIds: nodeIds, attributes: attributes)
    }

    private static func parseBoundaryLine(_ trimmed: String, line: Int, col: Int) throws -> CanvasDSLBoundary {
        let f = try parseAnnotationFields(trimmed, keyword: "boundary", expectedSyntax: "boundary <id> \"Label\" nodes:[...]", line: line, col: col)
        return CanvasDSLBoundary(
            id: f.id, rootNodeId: f.attributes["root"] ?? f.nodeIds.first ?? "", nodeIds: f.nodeIds,
            title: f.title, colorHex: f.attributes["color"] ?? "#3B82F6", isDashed: boolAttr(f.attributes, "dashed", default: true)
        )
    }

    private static func parseSummaryLine(_ trimmed: String, line: Int, col: Int) throws -> CanvasDSLSummary {
        let f = try parseAnnotationFields(trimmed, keyword: "summary", expectedSyntax: "summary <id> \"Label\" parent:<id> nodes:[...]", line: line, col: col)
        let parentId = f.parameters.range(of: "parent:").map { trim(f.parameters[$0.upperBound...].prefix(while: { !$0.isWhitespace })) } ?? ""
        return CanvasDSLSummary(id: f.id, parentNodeId: parentId, targetNodeIds: f.nodeIds, title: f.title, colorHex: f.attributes["color"] ?? "#8B5CF6")
    }

    private static func buildNode(
        id: String, parentId: String?, title: String, isFloating: Bool,
        pageId: String?, attrs: [String: String], labels: [String]
    ) -> CanvasDSLNode {
        let start = attrs["start"], end = attrs["end"], progress = attrs["progress"].flatMap(Int.init)
        let assignee = attrs["assignee"], milestone = boolAttr(attrs, "milestone")
        let schedule = (start != nil || end != nil || progress != nil || assignee != nil || milestone)
            ? CanvasDSLTaskSchedule(startDateISO: start, endDateISO: end, progress: progress, assignee: assignee, isMilestone: milestone)
            : nil

        return CanvasDSLNode(
            id: id, parentId: parentId, title: title, noteText: "", quoteText: nil, sourcePageIndex: nil,
            shape: attrs["shape"], colorHex: attrs["color"],
            fillHex: attrs["fill"] ?? attrs["fillColor"], strokeHex: attrs["stroke"] ?? attrs["strokeColor"],
            fontColorHex: attrs["fontColor"], marker: attrs["marker"].flatMap(MindMapMarker.init(rawValue:)),
            stickerRaw: attrs["sticker"], labels: labels, hyperlinkURL: attrs["url"],
            equationLatex: attrs["latex"], calloutText: attrs["callout"],
            isCollapsed: boolAttr(attrs, "collapsed"), isFloating: isFloating,
            preferredSide: attrs["side"].flatMap(MindMapBranchSide.init(rawValue:)) ?? .auto,
            schedule: schedule, frame: extractRect(from: attrs), styleRaw: attrs["style"],
            linkedNoteId: attrs["noteId"].flatMap(UUID.init(uuidString:)), linkedNoteTitle: attrs["note"],
            linkedStudyDocumentId: attrs["studyDocId"].flatMap(UUID.init(uuidString:)),
            linkedStudyExcerptId: attrs["excerptId"].flatMap(UUID.init(uuidString:)),
            linkedBlockPageId: attrs["blockPageId"].flatMap(UUID.init(uuidString:)),
            pageId: pageId, cellId: pageId == nil ? nil : attrs["cellId"]
        )
    }

    private static func extractRect(from attrs: [String: String]) -> CanvasDSLRect? {
        let x = attrs["x"].flatMap(Double.init), y = attrs["y"].flatMap(Double.init)
        let w = attrs["w"].flatMap(Double.init) ?? attrs["width"].flatMap(Double.init)
        let h = attrs["h"].flatMap(Double.init) ?? attrs["height"].flatMap(Double.init)
        guard x != nil || y != nil || w != nil || h != nil else { return nil }
        return CanvasDSLRect(x: x ?? 80, y: y ?? 80, width: w ?? 180, height: h ?? 64)
    }

    private static func isLikelyBracketedTitleSuffix(_ attrString: String) -> Bool {
        let trimmed = trim(attrString)
        guard !trimmed.isEmpty, !trimmed.contains(":"), !trimmed.contains("="), !trimmed.contains(",") else { return false }
        let lower = trimmed.lowercased()
        return lower != "dashed" && lower != "collapsed" && lower != "milestone"
    }
}
