import Foundation
import CoreGraphics

// MARK: - Unified Bidirectional Canvas DSL Engine

public enum AexusCanvasDSL {
    // MARK: - 1. Parser

    public static func parse(_ text: String) -> Result<CanvasDSLDocument, [CanvasDSLDiagnostic]> {
        let normalizedText = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalizedText.components(separatedBy: "\n")

        var diagnostics: [CanvasDSLDiagnostic] = []
        var sawHeaderMagic = false
        var parsedKind: CanvasDSLKind?
        var docTitle = "Untitled Canvas"
        var direction: CanvasDSLDirection?
        var structure: MindMapStructure = .mindMap
        var themeId = "classicPaper"
        var lineStyleRaw = "tapered"
        var branchColorModeRaw = "rainbow"
        var numberingStyleRaw = "none"

        var nodes: [CanvasDSLNode] = []
        var groups: [CanvasDSLGroup] = []
        var edges: [CanvasDSLEdge] = []
        var boundaries: [CanvasDSLBoundary] = []
        var summaries: [CanvasDSLSummary] = []
        var pages: [DrawioPageSummary] = []

        var seenNodeOrGroupIds: [String: Int] = [:]
        var seenEdgeIds = Set<String>()
        var seenBoundaryIds = Set<String>()
        var seenSummaryIds = Set<String>()
        var seenPageIds = Set<String>()
        var autoNodeCounter = 0
        var autoEdgeCounter = 0

        // Deferred reference checks with exact (line, column)
        var edgeRefs: [(line: Int, col: Int, src: String, dst: String, pageId: String?)] = []
        var diagramCellsByPage: [String: Set<String>] = [:]
        var vertexAliasesByPage: [String: Set<String>] = [:]
        var boundaryRefs: [(line: Int, col: Int, rootId: String, nodeIds: [String])] = []
        var summaryRefs: [(line: Int, col: Int, parentId: String, nodeIds: [String])] = []

        // MindMap state
        var indentStack: [(indent: Int, nodeId: String)] = []
        var lastMindMapNodeId: String?

        // Diagram state
        enum BlockScope {
            case page(id: String)
            case group(id: String)
        }
        var blockStack: [(scope: BlockScope, openLine: Int, openCol: Int)] = []
        var currentPageId: String = "page-1"
        var implicitPageUsed = false

        func registerDiagramCell(_ id: String, pageId: String, line: Int, col: Int) {
            if id.isEmpty || id == "0" || id == "1" || !(diagramCellsByPage[pageId, default: []].insert(id).inserted) {
                diagnostics.append(CanvasDSLDiagnostic(line: line, column: col, severity: .error,
                    message: "Invalid or duplicate Draw.io cell ID '\(id)' on page '\(pageId)'."))
            }
        }

        func nextNodeId() -> String {
            while true {
                autoNodeCounter += 1
                let candidate = "n\(autoNodeCounter)"
                if seenNodeOrGroupIds[candidate] == nil {
                    return candidate
                }
            }
        }

        func nextEdgeId() -> String {
            while true {
                autoEdgeCounter += 1
                let candidate = "e\(autoEdgeCounter)"
                if !seenEdgeIds.contains(candidate) {
                    return candidate
                }
            }
        }

        func registerNodeOrGroupId(_ id: String, line: Int, col: Int) -> Bool {
            if let firstLine = seenNodeOrGroupIds[id] {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: line,
                    column: col,
                    severity: .error,
                    message: "Duplicate identifier '\(id)' (already defined on line \(firstLine))."
                ))
                return false
            }
            seenNodeOrGroupIds[id] = line
            return true
        }

        func ensurePage(_ id: String, name: String) {
            if !seenPageIds.contains(id) {
                seenPageIds.insert(id)
                pages.append(DrawioPageSummary(id: id, name: name, index: pages.count))
            }
        }

        func currentGroupId() -> String? {
            for item in blockStack.reversed() {
                if case .group(let gid) = item.scope {
                    return gid
                }
            }
            return nil
        }

        func activePageId() -> String {
            for item in blockStack.reversed() {
                if case .page(let pid) = item.scope {
                    return pid
                }
            }
            return currentPageId
        }

        for (zeroIdx, rawLine) in rawLines.enumerated() {
            let lineNo = zeroIdx + 1
            let expandedIndent = expandLeadingIndent(rawLine)
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let firstCol = expandedIndent + 1

            if trimmed.isEmpty || trimmed.hasPrefix("//") || trimmed.hasPrefix("%%") {
                continue
            }

            if !sawHeaderMagic {
                if trimmed == "aexus-canvas v1" {
                    sawHeaderMagic = true
                    continue
                } else {
                    diagnostics.append(CanvasDSLDiagnostic(
                        line: lineNo,
                        column: firstCol,
                        severity: .error,
                        message: "Expected 'aexus-canvas v1' header before '\(trimmed)'."
                    ))
                    // Continue parsing to collect further diagnostics if header is missing
                    sawHeaderMagic = true
                }
            }

            // Header key-value lines (only before body statements, or at top level)
            if isHeaderKeyLine(trimmed) && blockStack.isEmpty && indentStack.isEmpty && parsedKind == nil || isHeaderKeyLine(trimmed) && blockStack.isEmpty && indentStack.isEmpty && !trimmed.hasPrefix("-") && !trimmed.hasPrefix(">") && !trimmed.hasPrefix("node ") && !trimmed.hasPrefix("group ") && !trimmed.hasPrefix("edge ") && !trimmed.hasPrefix("page ") && !trimmed.hasPrefix("floating ") && !trimmed.hasPrefix("boundary ") && !trimmed.hasPrefix("summary ") && !trimmed.hasPrefix("link ") {
                if let colonIdx = trimmed.firstIndex(of: ":") {
                    let key = trimmed[..<colonIdx].trimmingCharacters(in: .whitespaces)
                    let rawVal = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    let val: String
                    if rawVal.hasPrefix("\"") {
                        switch unquotePrefix(rawVal, line: lineNo, col: firstCol) {
                        case .success(let parsed):
                            val = parsed.value
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    } else {
                        val = rawVal
                    }

                    switch key {
                    case "kind":
                        if let k = CanvasDSLKind(rawValue: val.lowercased()) {
                            parsedKind = k
                        } else {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Invalid kind '\(val)'. Expected 'mindmap' or 'diagram'."
                            ))
                        }
                    case "title":
                        docTitle = val.isEmpty ? "Untitled Canvas" : val
                    case "direction":
                        if let d = CanvasDSLDirection(rawValue: val.uppercased()) {
                            direction = d
                        } else {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Invalid direction '\(val)'. Expected LR, TB, RL, or BT."
                            ))
                        }
                    case "structure":
                        structure = MindMapStructure.fromRaw(val)
                    case "theme":
                        if !val.isEmpty { themeId = val }
                    case "lineStyle":
                        if !val.isEmpty { lineStyleRaw = val }
                    case "branchColor":
                        if !val.isEmpty { branchColorModeRaw = val }
                    case "numbering":
                        if !val.isEmpty { numberingStyleRaw = val }
                    default:
                        diagnostics.append(CanvasDSLDiagnostic(
                            line: lineNo,
                            column: firstCol,
                            severity: .warning,
                            message: "Unknown header key '\(key)'."
                        ))
                    }
                    continue
                }
            }

            guard let activeKind = parsedKind else {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: lineNo,
                    column: firstCol,
                    severity: .error,
                    message: "Missing 'kind: mindmap | diagram' header before body statement."
                ))
                // Infer best-effort kind to keep scanning for additional errors
                if trimmed.hasPrefix("-") || trimmed.hasPrefix("floating ") {
                    parsedKind = .mindmap
                } else {
                    parsedKind = .diagram
                }
                // Re-process under inferred kind
                let kindNow = parsedKind!
                _ = kindNow
                continue
            }

            // Closing brace '}'
            if trimmed == "}" {
                if blockStack.isEmpty {
                    diagnostics.append(CanvasDSLDiagnostic(
                        line: lineNo,
                        column: firstCol,
                        severity: .error,
                        message: "Unexpected closing brace '}' with no matching opening block."
                    ))
                } else {
                    _ = blockStack.removeLast()
                }
                continue
            }

            switch activeKind {
            case .mindmap:
                if trimmed.hasPrefix(">>") {
                    guard let targetId = lastMindMapNodeId,
                          let idx = nodes.firstIndex(where: { $0.id == targetId }) else {
                        diagnostics.append(CanvasDSLDiagnostic(
                            line: lineNo,
                            column: firstCol,
                            severity: .error,
                            message: "Quote line '>>' must follow a topic node."
                        ))
                        continue
                    }
                    let rest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    let (bodyText, attrString, attrError) = splitTrailingAttributes(rest, line: lineNo, col: firstCol)
                    if let attrError {
                        diagnostics.append(attrError)
                        continue
                    }
                    let quoteValue: String
                    if bodyText.hasPrefix("\"") {
                        switch unquotePrefix(bodyText, line: lineNo, col: firstCol) {
                        case .success(let res): quoteValue = res.value
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    } else {
                        quoteValue = bodyText
                    }
                    nodes[idx].quoteText = quoteValue
                    if let attrString {
                        switch parseAttributes(attrString, line: lineNo, col: firstCol) {
                        case .success(let attrs):
                            if let pageStr = attrs["page"], let pageVal = Int(pageStr) {
                                nodes[idx].sourcePageIndex = max(0, pageVal)
                            }
                        case .failure(let diag):
                            diagnostics.append(diag)
                        }
                    }
                    continue
                }

                if trimmed.hasPrefix(">") {
                    guard let targetId = lastMindMapNodeId,
                          let idx = nodes.firstIndex(where: { $0.id == targetId }) else {
                        diagnostics.append(CanvasDSLDiagnostic(
                            line: lineNo,
                            column: firstCol,
                            severity: .error,
                            message: "Note line '>' must follow a topic node."
                        ))
                        continue
                    }
                    let noteLine = String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                    if nodes[idx].noteText.isEmpty {
                        nodes[idx].noteText = noteLine
                    } else {
                        nodes[idx].noteText += "\n" + noteLine
                    }
                    continue
                }

                if trimmed.hasPrefix("- ") || trimmed == "-" {
                    let rest = String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                    let (titlePart, rawAttrString, attrError) = splitTrailingAttributes(rest, line: lineNo, col: firstCol)
                    if let attrError {
                        diagnostics.append(attrError)
                        continue
                    }
                    let title: String
                    let attrString: String?
                    if titlePart.hasPrefix("\"") {
                        switch unquotePrefix(titlePart, line: lineNo, col: firstCol) {
                        case .success(let res):
                            if !res.remainder.trimmingCharacters(in: .whitespaces).isEmpty {
                                diagnostics.append(CanvasDSLDiagnostic(
                                    line: lineNo,
                                    column: firstCol,
                                    severity: .error,
                                    message: "Unexpected tokens '\(res.remainder)' after quoted topic title."
                                ))
                                continue
                            }
                            title = res.value
                            attrString = rawAttrString
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    } else if let rawAttr = rawAttrString, isLikelyBracketedTitleSuffix(rawAttr) {
                        title = titlePart.isEmpty ? "[\(rawAttr)]" : "\(titlePart) [\(rawAttr)]"
                        attrString = nil
                    } else {
                        title = titlePart
                        attrString = rawAttrString
                    }

                    if title.isEmpty {
                        diagnostics.append(CanvasDSLDiagnostic(
                            line: lineNo,
                            column: firstCol,
                            severity: .error,
                            message: "Topic title cannot be empty."
                        ))
                        continue
                    }

                    var attrs: [String: String] = [:]
                    var labelsList: [String] = []
                    if let attrString {
                        switch parseAttributesWithMultiValues(attrString, line: lineNo, col: firstCol) {
                        case .success(let parsed):
                            attrs = parsed.single
                            labelsList = parsed.tags
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    }

                    // Validate indentation stack
                    let parentId: String?
                    if indentStack.isEmpty {
                        if expandedIndent != 0 {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Root topic must start at column 1 without leading indentation."
                            ))
                            continue
                        }
                        parentId = nil
                    } else {
                        guard let top = indentStack.last else {
                            parentId = nil
                            continue
                        }
                        let topIndent = top.indent
                        if expandedIndent > topIndent {
                            parentId = top.nodeId
                        } else {
                            let matchesActiveLevel = indentStack.contains { $0.indent == expandedIndent }
                            guard matchesActiveLevel else {
                                diagnostics.append(CanvasDSLDiagnostic(
                                    line: lineNo,
                                    column: firstCol,
                                    severity: .error,
                                    message: "Inconsistent indentation at column \(firstCol): does not match any active sibling indentation level."
                                ))
                                continue
                            }
                            while let last = indentStack.last, last.indent >= expandedIndent {
                                indentStack.removeLast()
                            }
                            if let parent = indentStack.last {
                                parentId = parent.nodeId
                            } else if expandedIndent == 0 {
                                parentId = nil
                            } else {
                                diagnostics.append(CanvasDSLDiagnostic(
                                    line: lineNo,
                                    column: firstCol,
                                    severity: .error,
                                    message: "Inconsistent indentation at column \(firstCol)."
                                ))
                                continue
                            }
                        }
                    }

                    let nodeId = attrs["id"]?.trimmingCharacters(in: .whitespaces).isEmpty == false
                        ? attrs["id"]!
                        : nextNodeId()
                    _ = registerNodeOrGroupId(nodeId, line: lineNo, col: firstCol)

                    let node = buildNode(
                        id: nodeId,
                        parentId: parentId,
                        title: title,
                        isFloating: false,
                        pageId: nil,
                        attrs: attrs,
                        labels: labelsList
                    )
                    nodes.append(node)
                    indentStack.append((indent: expandedIndent, nodeId: nodeId))
                    lastMindMapNodeId = nodeId
                    continue
                }

                if trimmed.hasPrefix("floating ") {
                    let rest = String(trimmed.dropFirst("floating ".count)).trimmingCharacters(in: .whitespaces)
                    let (titlePart, rawAttrString, attrError) = splitTrailingAttributes(rest, line: lineNo, col: firstCol)
                    if let attrError {
                        diagnostics.append(attrError)
                        continue
                    }
                    let title: String
                    let attrString: String?
                    if titlePart.hasPrefix("\"") {
                        switch unquotePrefix(titlePart, line: lineNo, col: firstCol) {
                        case .success(let res):
                            title = res.value
                            attrString = rawAttrString
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    } else if let rawAttr = rawAttrString, isLikelyBracketedTitleSuffix(rawAttr) {
                        title = titlePart.isEmpty ? "[\(rawAttr)]" : "\(titlePart) [\(rawAttr)]"
                        attrString = nil
                    } else {
                        title = titlePart
                        attrString = rawAttrString
                    }
                    var attrs: [String: String] = [:]
                    var labelsList: [String] = []
                    if let attrString {
                        switch parseAttributesWithMultiValues(attrString, line: lineNo, col: firstCol) {
                        case .success(let parsed):
                            attrs = parsed.single
                            labelsList = parsed.tags
                        case .failure(let diag):
                            diagnostics.append(diag)
                            continue
                        }
                    }
                    let nodeId = attrs["id"]?.trimmingCharacters(in: .whitespaces).isEmpty == false
                        ? attrs["id"]!
                        : nextNodeId()
                    _ = registerNodeOrGroupId(nodeId, line: lineNo, col: firstCol)

                    var node = buildNode(
                        id: nodeId,
                        parentId: nil,
                        title: title.isEmpty ? "Floating Topic" : title,
                        isFloating: true,
                        pageId: nil,
                        attrs: attrs,
                        labels: labelsList
                    )
                    if node.frame == nil {
                        node.frame = CanvasDSLRect(x: 280, y: -140, width: 160, height: 48)
                    }
                    nodes.append(node)
                    indentStack = [(indent: expandedIndent, nodeId: nodeId)]
                    lastMindMapNodeId = nodeId
                    continue
                }

                if trimmed.hasPrefix("boundary ") {
                    switch parseBoundaryLine(trimmed, line: lineNo, col: firstCol) {
                    case .success(let parsed):
                        if !seenBoundaryIds.insert(parsed.boundary.id).inserted {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Duplicate boundary identifier '\(parsed.boundary.id)'."
                            ))
                        } else {
                            boundaries.append(parsed.boundary)
                            boundaryRefs.append((line: lineNo, col: firstCol, rootId: parsed.boundary.rootNodeId, nodeIds: parsed.boundary.nodeIds))
                        }
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    lastMindMapNodeId = nil
                    continue
                }

                if trimmed.hasPrefix("summary ") {
                    switch parseSummaryLine(trimmed, line: lineNo, col: firstCol) {
                    case .success(let parsed):
                        if !seenSummaryIds.insert(parsed.summary.id).inserted {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Duplicate summary identifier '\(parsed.summary.id)'."
                            ))
                        } else {
                            summaries.append(parsed.summary)
                            summaryRefs.append((line: lineNo, col: firstCol, parentId: parsed.summary.parentNodeId, nodeIds: parsed.summary.targetNodeIds))
                        }
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    lastMindMapNodeId = nil
                    continue
                }

                if trimmed.hasPrefix("link ") {
                    switch parseEdgeOrLinkLine(trimmed, keyword: "link", defaultId: nextEdgeId(), pageId: nil, line: lineNo, col: firstCol, isMindMapLink: true) {
                    case .success(let edge):
                        if !seenEdgeIds.insert(edge.id).inserted {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Duplicate link identifier '\(edge.id)'."
                            ))
                        } else {
                            edges.append(edge)
                            edgeRefs.append((line: lineNo, col: firstCol, src: edge.sourceId, dst: edge.targetId, pageId: nil))
                        }
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    lastMindMapNodeId = nil
                    continue
                }

                diagnostics.append(CanvasDSLDiagnostic(
                    line: lineNo,
                    column: firstCol,
                    severity: .error,
                    message: "Unrecognized mindmap statement '\(trimmed)'."
                ))

            case .diagram:
                if trimmed.hasPrefix("page ") {
                    if !blockStack.isEmpty {
                        diagnostics.append(CanvasDSLDiagnostic(
                            line: lineNo,
                            column: firstCol,
                            severity: .error,
                            message: "'page' blocks cannot be nested inside another block."
                        ))
                        continue
                    }
                    switch parseContainerHeader(trimmed, keyword: "page", line: lineNo, col: firstCol) {
                    case .success(let parsed):
                        if !parsed.hasOpeningBrace {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Expected '{' at end of 'page' declaration."
                            ))
                            continue
                        }
                        ensurePage(parsed.id, name: parsed.label)
                        currentPageId = parsed.id
                        blockStack.append((scope: .page(id: parsed.id), openLine: lineNo, openCol: firstCol))
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    continue
                }

                if trimmed.hasPrefix("group ") {
                    if blockStack.isEmpty {
                        implicitPageUsed = true
                        ensurePage("page-1", name: "Page-1")
                    }
                    switch parseContainerHeader(trimmed, keyword: "group", line: lineNo, col: firstCol) {
                    case .success(let parsed):
                        if !parsed.hasOpeningBrace {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Expected '{' at end of 'group' declaration."
                            ))
                            continue
                        }
                        let parentGroup = currentGroupId()
                        let pid = activePageId()
                        _ = registerNodeOrGroupId(parsed.id, line: lineNo, col: firstCol)
                        registerDiagramCell(parsed.attrs["cellId"] ?? parsed.id, pageId: pid, line: lineNo, col: firstCol)
                        vertexAliasesByPage[pid, default: []].insert(parsed.id)
                        let frame = extractRect(from: parsed.attrs)
                        let group = CanvasDSLGroup(
                            id: parsed.id,
                            parentGroupId: parentGroup,
                            label: parsed.label,
                            frame: frame,
                            fillHex: parsed.attrs["fill"] ?? parsed.attrs["fillColor"],
                            strokeHex: parsed.attrs["stroke"] ?? parsed.attrs["strokeColor"],
                            styleRaw: parsed.attrs["style"],
                            pageId: pid,
                            cellId: parsed.attrs["cellId"]
                        )
                        groups.append(group)
                        blockStack.append((scope: .group(id: parsed.id), openLine: lineNo, openCol: firstCol))
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    continue
                }

                if trimmed.hasPrefix("node ") {
                    if blockStack.isEmpty {
                        implicitPageUsed = true
                        ensurePage("page-1", name: "Page-1")
                    }
                    switch parseDiagramNodeLine(trimmed, line: lineNo, col: firstCol) {
                    case .success(let parsed):
                        _ = registerNodeOrGroupId(parsed.id, line: lineNo, col: firstCol)
                        registerDiagramCell(parsed.attrs["cellId"] ?? parsed.id, pageId: activePageId(), line: lineNo, col: firstCol)
                        vertexAliasesByPage[activePageId(), default: []].insert(parsed.id)
                        let node = buildNode(
                            id: parsed.id,
                            parentId: currentGroupId(),
                            title: parsed.label,
                            isFloating: false,
                            pageId: activePageId(),
                            attrs: parsed.attrs,
                            labels: parsed.labels
                        )
                        nodes.append(node)
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    continue
                }

                if trimmed.hasPrefix("edge ") {
                    if blockStack.isEmpty {
                        implicitPageUsed = true
                        ensurePage("page-1", name: "Page-1")
                    }
                    switch parseEdgeOrLinkLine(trimmed, keyword: "edge", defaultId: nextEdgeId(), pageId: activePageId(), line: lineNo, col: firstCol, isMindMapLink: false) {
                    case .success(let edge):
                        registerDiagramCell(edge.cellId ?? edge.id, pageId: activePageId(), line: lineNo, col: firstCol)
                        if !seenEdgeIds.insert(edge.id).inserted {
                            diagnostics.append(CanvasDSLDiagnostic(
                                line: lineNo,
                                column: firstCol,
                                severity: .error,
                                message: "Duplicate edge identifier '\(edge.id)'."
                            ))
                        } else {
                            edges.append(edge)
                            edgeRefs.append((line: lineNo, col: firstCol, src: edge.sourceId, dst: edge.targetId, pageId: edge.pageId))
                        }
                    case .failure(let diag):
                        diagnostics.append(diag)
                    }
                    continue
                }

                diagnostics.append(CanvasDSLDiagnostic(
                    line: lineNo,
                    column: firstCol,
                    severity: .error,
                    message: "Unrecognized diagram statement '\(trimmed)'."
                ))
            }
        }

        if !sawHeaderMagic {
            diagnostics.append(CanvasDSLDiagnostic(
                line: 1,
                column: 1,
                severity: .error,
                message: "Missing required 'aexus-canvas v1' header."
            ))
        }
        if parsedKind == nil {
            diagnostics.append(CanvasDSLDiagnostic(
                line: 1,
                column: 1,
                severity: .error,
                message: "Missing required 'kind: mindmap | diagram' header."
            ))
        }
        for unclosed in blockStack {
            diagnostics.append(CanvasDSLDiagnostic(
                line: unclosed.openLine,
                column: unclosed.openCol,
                severity: .error,
                message: "Unclosed block '{' opened at line \(unclosed.openLine):\(unclosed.openCol)."
            ))
        }

        // Semantic reference checks
        for ref in edgeRefs {
            let validSource = ref.pageId.map { vertexAliasesByPage[$0]?.contains(ref.src) == true } ?? (seenNodeOrGroupIds[ref.src] != nil)
            let validTarget = ref.pageId.map { vertexAliasesByPage[$0]?.contains(ref.dst) == true } ?? (seenNodeOrGroupIds[ref.dst] != nil)
            if !validSource {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Dangling edge/link source '\(ref.src)' does not match any declared node or group."
                ))
            }
            if !validTarget {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Dangling edge/link target '\(ref.dst)' does not match any declared node or group."
                ))
            }
        }

        for ref in boundaryRefs {
            if !ref.rootId.isEmpty && seenNodeOrGroupIds[ref.rootId] == nil {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Boundary root node '\(ref.rootId)' does not exist."
                ))
            }
            for nid in ref.nodeIds where seenNodeOrGroupIds[nid] == nil {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Boundary references unknown node '\(nid)'."
                ))
            }
        }

        for ref in summaryRefs {
            if !ref.parentId.isEmpty && seenNodeOrGroupIds[ref.parentId] == nil {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Summary parent node '\(ref.parentId)' does not exist."
                ))
            }
            for nid in ref.nodeIds where seenNodeOrGroupIds[nid] == nil {
                diagnostics.append(CanvasDSLDiagnostic(
                    line: ref.line,
                    column: ref.col,
                    severity: .error,
                    message: "Summary references unknown target node '\(nid)'."
                ))
            }
        }

        if !diagnostics.filter({ $0.severity == .error }).isEmpty {
            return .failure(diagnostics)
        }

        let finalKind = parsedKind ?? .diagram
        if finalKind == .mindmap && nodes.isEmpty {
            return .failure([
                CanvasDSLDiagnostic(
                    line: 1,
                    column: 1,
                    severity: .error,
                    message: "Mindmap document must contain at least one root topic."
                )
            ])
        }

        // Resolve inferred parentNodeId for summaries if omitted
        let nodeById = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let resolvedSummaries = summaries.map { summary -> CanvasDSLSummary in
            var copy = summary
            if copy.parentNodeId.isEmpty, let firstTarget = copy.targetNodeIds.first {
                copy.parentNodeId = nodeById[firstTarget]?.parentId ?? nodes.first?.id ?? ""
            }
            return copy
        }

        // Resolve inferred rootNodeId for boundaries if omitted
        let resolvedBoundaries = boundaries.map { boundary -> CanvasDSLBoundary in
            var copy = boundary
            if copy.rootNodeId.isEmpty, let firstTarget = copy.nodeIds.first {
                copy.rootNodeId = firstTarget
            }
            return copy
        }

        let resolvedPages: [DrawioPageSummary] = {
            if !pages.isEmpty { return pages }
            return [DrawioPageSummary(id: "page-1", name: implicitPageUsed ? "Page-1" : docTitle, index: 0)]
        }()

        let doc = CanvasDSLDocument(
            version: 1,
            kind: finalKind,
            title: docTitle,
            direction: direction ?? .LR,
            structure: structure,
            themeId: themeId,
            lineStyleRaw: lineStyleRaw,
            branchColorModeRaw: branchColorModeRaw,
            numberingStyleRaw: numberingStyleRaw,
            nodes: buildTreeChildrenIfMindmap(kind: finalKind, flatNodes: nodes),
            groups: groups,
            edges: edges,
            boundaries: resolvedBoundaries,
            summaries: resolvedSummaries,
            pages: resolvedPages
        )
        return .success(doc)
    }

    // MARK: - Attribute & Line Parsing Helpers

    private static func expandLeadingIndent(_ line: String) -> Int {
        var count = 0
        for ch in line {
            if ch == " " { count += 1 }
            else if ch == "\t" { count += 2 }
            else { break }
        }
        return count
    }

    private static func isHeaderKeyLine(_ trimmed: String) -> Bool {
        let prefixes = ["kind:", "title:", "direction:", "structure:", "theme:", "lineStyle:", "branchColor:", "numbering:"]
        return prefixes.contains { trimmed.hasPrefix($0) }
    }

    private static func unquotePrefix(
        _ text: String,
        line: Int,
        col: Int
    ) -> Result<(value: String, remainder: String), CanvasDSLDiagnostic> {
        guard text.hasPrefix("\"") else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected opening quote '\"'."))
        }
        var out = ""
        var escaping = false
        var idx = text.index(after: text.startIndex)
        while idx < text.endIndex {
            let ch = text[idx]
            if escaping {
                switch ch {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                default: out.append(ch)
                }
                escaping = false
            } else if ch == "\\" {
                escaping = true
            } else if ch == "\"" {
                let rem = String(text[text.index(after: idx)...])
                return .success((out, rem))
            } else {
                out.append(ch)
            }
            idx = text.index(after: idx)
        }
        return .failure(CanvasDSLDiagnostic(
            line: line,
            column: col,
            severity: .error,
            message: "Unclosed string literal starting at line \(line)."
        ))
    }

    private static func splitTrailingAttributes(
        _ input: String,
        line: Int,
        col: Int
    ) -> (head: String, attrString: String?, error: CanvasDSLDiagnostic?) {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("]") else {
            return (trimmed, nil, nil)
        }
        // Scan outside quotes and [[...]] wiki spans to find matching '[' for the trailing ']'
        var inQuotes = false
        var escaping = false
        var inWikiSpan = false
        var depth = 0
        var openBracketIdx: String.Index?

        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            let ch = trimmed[idx]
            let nextIdx = trimmed.index(after: idx)
            if inWikiSpan {
                if ch == "]", nextIdx < trimmed.endIndex, trimmed[nextIdx] == "]" {
                    inWikiSpan = false
                    idx = trimmed.index(after: nextIdx)
                    continue
                }
                idx = nextIdx
                continue
            }
            if escaping {
                escaping = false
            } else if ch == "\\" && inQuotes {
                escaping = true
            } else if ch == "\"" {
                inQuotes.toggle()
            } else if !inQuotes {
                if depth > 0, ch == "[", nextIdx < trimmed.endIndex, trimmed[nextIdx] == "[" {
                    inWikiSpan = true
                    idx = trimmed.index(after: nextIdx)
                    continue
                } else if ch == "[" {
                    if depth == 0 {
                        openBracketIdx = idx
                    }
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth < 0 {
                        return (trimmed, nil, CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unmatched ']' in attributes."))
                    }
                }
            }
            idx = nextIdx
        }

        if inQuotes {
            return (trimmed, nil, CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unclosed quote inside attribute list."))
        }
        if inWikiSpan {
            return (trimmed, nil, CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unclosed '[[...]]' reference inside attribute list."))
        }
        guard depth == 0, let openIdx = openBracketIdx else {
            return (trimmed, nil, CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unbalanced '[' / ']' in attribute list."))
        }

        let head = String(trimmed[..<openIdx]).trimmingCharacters(in: .whitespaces)
        let innerStart = trimmed.index(after: openIdx)
        let innerEnd = trimmed.index(before: trimmed.endIndex)
        let inner = String(trimmed[innerStart..<innerEnd]).trimmingCharacters(in: .whitespaces)
        return (head, inner, nil)
    }

    private static func parseAttributes(
        _ raw: String,
        line: Int,
        col: Int
    ) -> Result<[String: String], CanvasDSLDiagnostic> {
        parseAttributesWithMultiValues(raw, line: line, col: col).map(\.single)
    }

    private static func parseAttributesWithMultiValues(
        _ raw: String,
        line: Int,
        col: Int
    ) -> Result<(single: [String: String], tags: [String]), CanvasDSLDiagnostic> {
        let parts = splitTopLevelAttributeParts(raw)
        var single: [String: String] = [:]
        var tags: [String] = []

        for part in parts {
            let item = part.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { continue }

            // Handle pipe-linked note shorthand: `note:[[Title]] | noteId:UUID`
            if item.contains("|") && !item.hasPrefix("style:") && !item.hasPrefix("style=") {
                let subParts = splitRespectingQuotes(item, separator: "|")
                if subParts.count > 1 {
                    for sub in subParts {
                        switch parseSingleAttributePair(sub, line: line, col: col) {
                        case .success(let kv):
                            single[kv.key] = kv.value
                            if kv.key == "tag" || kv.key == "label" {
                                tags.append(kv.value)
                            }
                        case .failure(let diag):
                            return .failure(diag)
                        }
                    }
                    continue
                }
            }

            switch parseSingleAttributePair(item, line: line, col: col) {
            case .success(let kv):
                if kv.key == "tag" || kv.key == "label" {
                    tags.append(kv.value)
                } else if kv.key == "tags" || kv.key == "labels" {
                    let splitTags = kv.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    tags.append(contentsOf: splitTags)
                } else {
                    single[kv.key] = kv.value
                }
            case .failure(let diag):
                return .failure(diag)
            }
        }
        return .success((single, tags))
    }

    private static func parseSingleAttributePair(
        _ rawItem: String,
        line: Int,
        col: Int
    ) -> Result<(key: String, value: String), CanvasDSLDiagnostic> {
        let item = rawItem.trimmingCharacters(in: .whitespaces)
        if item == "dashed" { return .success(("dashed", "true")) }
        if item == "collapsed" { return .success(("collapsed", "true")) }
        if item == "milestone" { return .success(("milestone", "true")) }

        // Find first ':' or '=' outside quotes
        var sepIdx: String.Index?
        var inQuotes = false
        var escaping = false
        for i in item.indices {
            let ch = item[i]
            if escaping { escaping = false; continue }
            if ch == "\\" && inQuotes { escaping = true; continue }
            if ch == "\"" { inQuotes.toggle(); continue }
            if !inQuotes && (ch == ":" || ch == "=") {
                sepIdx = i
                break
            }
        }
        guard let sepIdx else {
            return .failure(CanvasDSLDiagnostic(
                line: line,
                column: col,
                severity: .error,
                message: "Expected 'key:value' or 'key=value' attribute in '\(item)'."
            ))
        }
        let key = String(item[..<sepIdx]).trimmingCharacters(in: .whitespaces)
        var rawVal = String(item[item.index(after: sepIdx)...]).trimmingCharacters(in: .whitespaces)
        if rawVal.hasPrefix("\"") {
            switch unquotePrefix(rawVal, line: line, col: col) {
            case .success(let res):
                rawVal = res.value
            case .failure(let diag):
                return .failure(diag)
            }
        } else if rawVal.hasPrefix("[[") && rawVal.hasSuffix("]]") && rawVal.count >= 4 {
            rawVal = String(rawVal.dropFirst(2).dropLast(2))
        }
        return .success((key, rawVal))
    }

    private static func splitTopLevelAttributeParts(_ raw: String) -> [String] {
        guard raw.utf8.contains(0x2C) else { return raw.isEmpty ? [] : [raw] }
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var escaping = false
        var inWikiSpan = false
        var bracketDepth = 0

        var idx = raw.startIndex
        while idx < raw.endIndex {
            let ch = raw[idx]
            let nextIdx = raw.index(after: idx)
            if inWikiSpan {
                if ch == "]", nextIdx < raw.endIndex, raw[nextIdx] == "]" {
                    inWikiSpan = false
                    current.append("]]")
                    idx = raw.index(after: nextIdx)
                    continue
                }
                current.append(ch)
                idx = nextIdx
                continue
            }
            if escaping {
                current.append(ch)
                escaping = false
                idx = nextIdx
                continue
            }
            if ch == "\\" && inQuotes {
                current.append(ch)
                escaping = true
                idx = nextIdx
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
                idx = nextIdx
                continue
            }
            if !inQuotes {
                if ch == "[", nextIdx < raw.endIndex, raw[nextIdx] == "[" {
                    inWikiSpan = true
                    current.append("[[")
                    idx = raw.index(after: nextIdx)
                    continue
                } else if ch == "[" { bracketDepth += 1 }
                else if ch == "]" { bracketDepth = max(0, bracketDepth - 1) }
                else if ch == "," && bracketDepth == 0 {
                    result.append(current)
                    current = ""
                    idx = nextIdx
                    continue
                }
            }
            current.append(ch)
            idx = nextIdx
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func splitRespectingQuotes(_ raw: String, separator: Character) -> [String] {
        guard raw.contains(separator) else { return raw.isEmpty ? [] : [raw] }
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var escaping = false
        var inWikiSpan = false
        var bracketDepth = 0

        var idx = raw.startIndex
        while idx < raw.endIndex {
            let ch = raw[idx]
            let nextIdx = raw.index(after: idx)
            if inWikiSpan {
                if ch == "]", nextIdx < raw.endIndex, raw[nextIdx] == "]" {
                    inWikiSpan = false
                    current.append("]]")
                    idx = raw.index(after: nextIdx)
                    continue
                }
                current.append(ch)
                idx = nextIdx
                continue
            }
            if escaping {
                current.append(ch)
                escaping = false
                idx = nextIdx
                continue
            }
            if ch == "\\" && inQuotes {
                current.append(ch)
                escaping = true
                idx = nextIdx
                continue
            }
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
                idx = nextIdx
                continue
            }
            if !inQuotes {
                if ch == "[", nextIdx < raw.endIndex, raw[nextIdx] == "[" {
                    inWikiSpan = true
                    current.append("[[")
                    idx = raw.index(after: nextIdx)
                    continue
                } else if ch == "[" {
                    bracketDepth += 1
                } else if ch == "]" {
                    bracketDepth = max(0, bracketDepth - 1)
                } else if ch == separator && bracketDepth == 0 {
                    result.append(current)
                    current = ""
                    idx = nextIdx
                    continue
                }
            }
            current.append(ch)
            idx = nextIdx
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func parseContainerHeader(
        _ trimmed: String,
        keyword: String,
        line: Int,
        col: Int
    ) -> Result<(id: String, label: String, attrs: [String: String], hasOpeningBrace: Bool), CanvasDSLDiagnostic> {
        var rest = String(trimmed.dropFirst(keyword.count)).trimmingCharacters(in: .whitespaces)
        var hasBrace = false
        if rest.hasSuffix("{") {
            hasBrace = true
            rest = String(rest.dropLast()).trimmingCharacters(in: .whitespaces)
        }

        let id: String
        let afterId: String
        if rest.hasPrefix("\"") {
            switch unquotePrefix(rest, line: line, col: col) {
            case .success(let prefix):
                id = prefix.value
                afterId = prefix.remainder.trimmingCharacters(in: .whitespaces)
            case .failure(let diag): return .failure(diag)
            }
        } else {
            guard let spaceIdx = rest.firstIndex(where: { $0.isWhitespace }) else {
                return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected '\(keyword) <id> \"Label\" {'."))
            }
            id = String(rest[..<spaceIdx])
            afterId = String(rest[spaceIdx...]).trimmingCharacters(in: .whitespaces)
        }

        let (labelHead, attrStr, attrErr) = splitTrailingAttributes(afterId, line: line, col: col)
        if let attrErr { return .failure(attrErr) }

        let label: String
        if labelHead.hasPrefix("\"") {
            switch unquotePrefix(labelHead, line: line, col: col) {
            case .success(let res): label = res.value
            case .failure(let diag): return .failure(diag)
            }
        } else {
            label = labelHead
        }

        var attrs: [String: String] = [:]
        if let attrStr {
            switch parseAttributes(attrStr, line: line, col: col) {
            case .success(let parsed): attrs = parsed
            case .failure(let diag): return .failure(diag)
            }
        }
        return .success((id, label.isEmpty ? id : label, attrs, hasBrace))
    }

    private static func parseDiagramNodeLine(
        _ trimmed: String,
        line: Int,
        col: Int
    ) -> Result<(id: String, label: String, attrs: [String: String], labels: [String]), CanvasDSLDiagnostic> {
        let rest = String(trimmed.dropFirst("node ".count)).trimmingCharacters(in: .whitespaces)
        guard let spaceIdx = rest.firstIndex(where: { $0.isWhitespace }) else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected 'node <id> \"Label\" [...]'."))
        }
        let id = String(rest[..<spaceIdx]).trimmingCharacters(in: .whitespaces)
        let afterId = String(rest[spaceIdx...]).trimmingCharacters(in: .whitespaces)

        let (labelHead, attrStr, attrErr) = splitTrailingAttributes(afterId, line: line, col: col)
        if let attrErr { return .failure(attrErr) }

        let label: String
        if labelHead.hasPrefix("\"") {
            switch unquotePrefix(labelHead, line: line, col: col) {
            case .success(let res): label = res.value
            case .failure(let diag): return .failure(diag)
            }
        } else {
            label = labelHead
        }

        var attrs: [String: String] = [:]
        var labelsList: [String] = []
        if let attrStr {
            switch parseAttributesWithMultiValues(attrStr, line: line, col: col) {
            case .success(let parsed):
                attrs = parsed.single
                labelsList = parsed.tags
            case .failure(let diag):
                return .failure(diag)
            }
        }
        return .success((id, label.isEmpty ? id : label, attrs, labelsList))
    }

    private static func parseEdgeOrLinkLine(
        _ trimmed: String,
        keyword: String,
        defaultId: String,
        pageId: String?,
        line: Int,
        col: Int,
        isMindMapLink: Bool
    ) -> Result<CanvasDSLEdge, CanvasDSLDiagnostic> {
        let rest = String(trimmed.dropFirst(keyword.count)).trimmingCharacters(in: .whitespaces)
        let (head, attrStr, attrErr) = splitTrailingAttributes(rest, line: line, col: col)
        if let attrErr { return .failure(attrErr) }

        guard let arrowRange = head.range(of: "->") else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected '->' in '\(keyword)' statement."))
        }
        let src = String(head[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let afterArrow = String(head[arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)

        let dst: String
        let label: String
        let labelSeparator = isMindMapLink ? afterArrow.firstIndex(of: ":") : afterArrow.indices.first { index in
            guard afterArrow[index] == ":" else { return false }
            let next = afterArrow.index(after: index)
            return next == afterArrow.endIndex || afterArrow[next].isWhitespace || afterArrow[next] == "\""
                || (index != afterArrow.startIndex && afterArrow[afterArrow.index(before: index)].isWhitespace)
        }
        if let separator = labelSeparator {
            dst = String(afterArrow[..<separator]).trimmingCharacters(in: .whitespaces)
            let rawLbl = String(afterArrow[afterArrow.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if rawLbl.hasPrefix("\"") {
                switch unquotePrefix(rawLbl, line: line, col: col) {
                case .success(let res): label = res.value
                case .failure(let diag): return .failure(diag)
                }
            } else {
                label = rawLbl
            }
        } else {
            dst = afterArrow
            label = ""
        }

        guard !src.isEmpty, !dst.isEmpty else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Both source and target identifiers are required for '\(keyword)'."))
        }

        var attrs: [String: String] = [:]
        if let attrStr {
            switch parseAttributes(attrStr, line: line, col: col) {
            case .success(let parsed): attrs = parsed
            case .failure(let diag): return .failure(diag)
            }
        }

        let eid = attrs["id"]?.isEmpty == false ? attrs["id"]! : defaultId
        let isDashed = attrs["dashed"].map { $0.lowercased() == "true" || $0 == "1" } ?? isMindMapLink

        return .success(CanvasDSLEdge(
            id: eid,
            sourceId: src,
            targetId: dst,
            label: label,
            colorHex: attrs["color"] ?? attrs["stroke"],
            isDashed: isDashed,
            arrow: attrs["arrow"],
            bendX: attrs["bendX"].flatMap(Double.init),
            bendY: attrs["bendY"].flatMap(Double.init),
            styleRaw: attrs["style"],
            pageId: pageId,
            cellId: isMindMapLink ? nil : attrs["cellId"]
        ))
    }

    private static func parseBoundaryLine(
        _ trimmed: String,
        line: Int,
        col: Int
    ) -> Result<(boundary: CanvasDSLBoundary, dummy: Bool), CanvasDSLDiagnostic> {
        let rest = String(trimmed.dropFirst("boundary ".count)).trimmingCharacters(in: .whitespaces)
        guard let spaceIdx = rest.firstIndex(where: { $0.isWhitespace }) else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected 'boundary <id> \"Label\" nodes:[...]'."))
        }
        let id = String(rest[..<spaceIdx]).trimmingCharacters(in: .whitespaces)
        var afterId = String(rest[spaceIdx...]).trimmingCharacters(in: .whitespaces)

        let label: String
        if afterId.hasPrefix("\"") {
            switch unquotePrefix(afterId, line: line, col: col) {
            case .success(let res):
                label = res.value
                afterId = res.remainder.trimmingCharacters(in: .whitespaces)
            case .failure(let diag):
                return .failure(diag)
            }
        } else {
            label = "Boundary"
        }

        var nodeIds: [String] = []
        var attrStr: String?
        if let nodesRange = afterId.range(of: "nodes:[") {
            let afterOpen = afterId[nodesRange.upperBound...]
            guard let closeIdx = afterOpen.firstIndex(of: "]") else {
                return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unclosed 'nodes:[...]' list in boundary."))
            }
            let inner = String(afterOpen[..<closeIdx])
            nodeIds = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let trailing = String(afterOpen[afterOpen.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
            if !trailing.isEmpty {
                let (_, parsedAttrs, attrErr) = splitTrailingAttributes(trailing, line: line, col: col)
                if let attrErr { return .failure(attrErr) }
                attrStr = parsedAttrs
            }
        } else if !afterId.isEmpty {
            let (_, parsedAttrs, attrErr) = splitTrailingAttributes(afterId, line: line, col: col)
            if let attrErr { return .failure(attrErr) }
            attrStr = parsedAttrs
        }

        var attrs: [String: String] = [:]
        if let attrStr {
            switch parseAttributes(attrStr, line: line, col: col) {
            case .success(let parsed): attrs = parsed
            case .failure(let diag): return .failure(diag)
            }
        }

        let rootId = attrs["root"] ?? nodeIds.first ?? ""
        let colorHex = attrs["color"] ?? "#3B82F6"
        let isDashed = attrs["dashed"].map { $0.lowercased() == "true" || $0 == "1" } ?? true

        return .success((
            CanvasDSLBoundary(id: id, rootNodeId: rootId, nodeIds: nodeIds, title: label, colorHex: colorHex, isDashed: isDashed),
            true
        ))
    }

    private static func parseSummaryLine(
        _ trimmed: String,
        line: Int,
        col: Int
    ) -> Result<(summary: CanvasDSLSummary, dummy: Bool), CanvasDSLDiagnostic> {
        let rest = String(trimmed.dropFirst("summary ".count)).trimmingCharacters(in: .whitespaces)
        guard let spaceIdx = rest.firstIndex(where: { $0.isWhitespace }) else {
            return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Expected 'summary <id> \"Label\" parent:<id> nodes:[...]'."))
        }
        let id = String(rest[..<spaceIdx]).trimmingCharacters(in: .whitespaces)
        var afterId = String(rest[spaceIdx...]).trimmingCharacters(in: .whitespaces)

        let label: String
        if afterId.hasPrefix("\"") {
            switch unquotePrefix(afterId, line: line, col: col) {
            case .success(let res):
                label = res.value
                afterId = res.remainder.trimmingCharacters(in: .whitespaces)
            case .failure(let diag):
                return .failure(diag)
            }
        } else {
            label = "Summary"
        }

        var parentId = ""
        if let pRange = afterId.range(of: "parent:") {
            let sub = afterId[pRange.upperBound...]
            let endIdx = sub.firstIndex(where: { $0.isWhitespace }) ?? sub.endIndex
            parentId = String(sub[..<endIdx]).trimmingCharacters(in: .whitespaces)
        }

        var nodeIds: [String] = []
        var attrStr: String?
        if let nodesRange = afterId.range(of: "nodes:[") {
            let afterOpen = afterId[nodesRange.upperBound...]
            guard let closeIdx = afterOpen.firstIndex(of: "]") else {
                return .failure(CanvasDSLDiagnostic(line: line, column: col, severity: .error, message: "Unclosed 'nodes:[...]' list in summary."))
            }
            let inner = String(afterOpen[..<closeIdx])
            nodeIds = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let trailing = String(afterOpen[afterOpen.index(after: closeIdx)...]).trimmingCharacters(in: .whitespaces)
            if !trailing.isEmpty {
                let (_, parsedAttrs, attrErr) = splitTrailingAttributes(trailing, line: line, col: col)
                if let attrErr { return .failure(attrErr) }
                attrStr = parsedAttrs
            }
        } else if !afterId.isEmpty {
            let (_, parsedAttrs, attrErr) = splitTrailingAttributes(afterId, line: line, col: col)
            if let attrErr { return .failure(attrErr) }
            attrStr = parsedAttrs
        }

        var attrs: [String: String] = [:]
        if let attrStr {
            switch parseAttributes(attrStr, line: line, col: col) {
            case .success(let parsed): attrs = parsed
            case .failure(let diag): return .failure(diag)
            }
        }

        let colorHex = attrs["color"] ?? "#8B5CF6"
        return .success((
            CanvasDSLSummary(id: id, parentNodeId: parentId, targetNodeIds: nodeIds, title: label, colorHex: colorHex),
            true
        ))
    }

    private static func buildNode(
        id: String,
        parentId: String?,
        title: String,
        isFloating: Bool,
        pageId: String?,
        attrs: [String: String],
        labels: [String]
    ) -> CanvasDSLNode {
        let marker = attrs["marker"].flatMap { MindMapMarker(rawValue: $0) }
        let side = attrs["side"].flatMap { MindMapBranchSide(rawValue: $0) } ?? .auto
        let frame = extractRect(from: attrs)
        let schedule: CanvasDSLTaskSchedule? = {
            let start = attrs["start"]
            let end = attrs["end"]
            let progress = attrs["progress"].flatMap(Int.init)
            let assignee = attrs["assignee"]
            let milestone = attrs["milestone"].map { $0.lowercased() == "true" || $0 == "1" } ?? false
            if start != nil || end != nil || progress != nil || assignee != nil || milestone {
                return CanvasDSLTaskSchedule(
                    startDateISO: start,
                    endDateISO: end,
                    progress: progress,
                    assignee: assignee,
                    isMilestone: milestone
                )
            }
            return nil
        }()

        return CanvasDSLNode(
            id: id,
            parentId: parentId,
            title: title,
            noteText: "",
            quoteText: nil,
            sourcePageIndex: nil,
            shape: attrs["shape"],
            colorHex: attrs["color"],
            fillHex: attrs["fill"] ?? attrs["fillColor"],
            strokeHex: attrs["stroke"] ?? attrs["strokeColor"],
            fontColorHex: attrs["fontColor"],
            marker: marker,
            stickerRaw: attrs["sticker"],
            labels: labels,
            hyperlinkURL: attrs["url"],
            equationLatex: attrs["latex"],
            calloutText: attrs["callout"],
            isCollapsed: attrs["collapsed"].map { $0.lowercased() == "true" || $0 == "1" } ?? false,
            isFloating: isFloating,
            preferredSide: side,
            schedule: schedule,
            frame: frame,
            styleRaw: attrs["style"],
            linkedNoteId: attrs["noteId"].flatMap { UUID(uuidString: $0) },
            linkedNoteTitle: attrs["note"],
            linkedStudyDocumentId: attrs["studyDocId"].flatMap { UUID(uuidString: $0) },
            linkedStudyExcerptId: attrs["excerptId"].flatMap { UUID(uuidString: $0) },
            linkedBlockPageId: attrs["blockPageId"].flatMap { UUID(uuidString: $0) },
            pageId: pageId,
            cellId: pageId == nil ? nil : attrs["cellId"]
        )
    }

    private static func extractRect(from attrs: [String: String]) -> CanvasDSLRect? {
        let x = attrs["x"].flatMap(Double.init)
        let y = attrs["y"].flatMap(Double.init)
        let w = attrs["w"].flatMap(Double.init) ?? attrs["width"].flatMap(Double.init)
        let h = attrs["h"].flatMap(Double.init) ?? attrs["height"].flatMap(Double.init)
        guard x != nil || y != nil || w != nil || h != nil else { return nil }
        return CanvasDSLRect(x: x ?? 80, y: y ?? 80, width: w ?? 180, height: h ?? 64)
    }

    private static func isLikelyBracketedTitleSuffix(_ attrString: String) -> Bool {
        let trimmed = attrString.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed.contains(":") || trimmed.contains("=") || trimmed.contains(",") {
            return false
        }
        let lower = trimmed.lowercased()
        if lower == "dashed" || lower == "collapsed" || lower == "milestone" {
            return false
        }
        return true
    }
}
