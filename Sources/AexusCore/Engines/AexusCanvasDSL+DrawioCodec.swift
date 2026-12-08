import Foundation
import CoreGraphics
import Compression

extension AexusCanvasDSL {
    // MARK: - 6. Draw.io XML Bidirectional Codec (Multi-Page, Nested Groups, `aexusNoteId`)

    public static func toDrawioXML(_ doc: CanvasDSLDocument) -> String {
        let laidOut = resolveDiagramLayout(doc.kind == .diagram ? doc : convert(doc, to: .diagram))
        let pages = laidOut.pages.isEmpty ? [DrawioPageSummary(id: "page-1", name: laidOut.title, index: 0)] : laidOut.pages
        let defaultPageId = pages.first?.id ?? "page-1"
        let flatNodes = resolvedDiagramNodes(laidOut)

        func esc(_ s: String) -> String { escapeXMLAttribute(s) }
        func geom(_ r: CanvasDSLRect) -> String {
            "<mxGeometry x=\"\(Int(r.x.rounded()))\" y=\"\(Int(r.y.rounded()))\" width=\"\(Int(r.width.rounded()))\" height=\"\(Int(r.height.rounded()))\" as=\"geometry\" />"
        }

        let diagramBlocks: [String] = pages.map { page in
            let pageGroups = laidOut.groups.filter { ($0.pageId ?? defaultPageId) == page.id }
            let pageNodes = flatNodes.filter { ($0.pageId ?? defaultPageId) == page.id }
            let pageEdges = laidOut.edges.filter { ($0.pageId ?? defaultPageId) == page.id }

            var cellLines = ["        <mxCell id=\"0\" />", "        <mxCell id=\"1\" parent=\"0\" />"]
            let validGroupIds = Set(pageGroups.map(\.id))
            let vertexCellIDs = Dictionary(
                pageGroups.map { ($0.id, $0.cellId ?? $0.id) } + pageNodes.map { ($0.id, $0.cellId ?? $0.id) },
                uniquingKeysWith: { first, _ in first }
            )

            for group in topologicalOrderGroups(pageGroups) {
                let rect = group.frame ?? CanvasDSLRect(x: 40, y: 40, width: 360, height: 220)
                let parentAttr = group.parentGroupId.flatMap { vertexCellIDs[$0] } ?? "1"
                let style = group.styleRaw ?? "swimlane;whiteSpace=wrap;html=1;rounded=1;arcSize=10;fillColor=\(group.fillHex ?? "#F8FAFC");strokeColor=\(group.strokeHex ?? "#64748B");fontStyle=1;startSize=28;"
                cellLines.append("        <mxCell id=\"\(esc(group.cellId ?? group.id))\" value=\"\(esc(escapeHTMLText(group.label)))\" style=\"\(esc(style))\" vertex=\"1\" parent=\"\(esc(parentAttr))\">\n          \(geom(rect))\n        </mxCell>")
            }

            for node in pageNodes {
                let rect = node.frame ?? CanvasDSLRect(x: 80, y: 80, width: 180, height: 64)
                let parentAttr = node.parentId.flatMap { validGroupIds.contains($0) ? vertexCellIDs[$0] : nil } ?? "1"
                let cellID = esc(node.cellId ?? node.id)
                let style = esc(resolveDrawioNodeStyle(node))
                let label = esc(buildDrawioNodeHTMLLabel(node))
                if let noteId = node.linkedNoteId {
                    let noteTitleAttr = node.linkedNoteTitle.flatMap { !$0.isEmpty && $0 != node.title ? " aexusNoteTitle=\"\(esc($0))\"" : nil } ?? ""
                    cellLines.append("        <UserObject label=\"\(label)\" aexusNoteId=\"\(noteId.uuidString)\"\(noteTitleAttr) id=\"\(cellID)\">\n          <mxCell style=\"\(style)\" vertex=\"1\" parent=\"\(esc(parentAttr))\">\n            \(geom(rect))\n          </mxCell>\n        </UserObject>")
                } else {
                    cellLines.append("        <mxCell id=\"\(cellID)\" value=\"\(label)\" style=\"\(style)\" vertex=\"1\" parent=\"\(esc(parentAttr))\">\n          \(geom(rect))\n        </mxCell>")
                }
            }

            for edge in pageEdges {
                let src = esc(vertexCellIDs[edge.sourceId] ?? edge.sourceId)
                let dst = esc(vertexCellIDs[edge.targetId] ?? edge.targetId)
                cellLines.append("        <mxCell id=\"\(esc(edge.cellId ?? edge.id))\" value=\"\(esc(escapeHTMLText(edge.label)))\" style=\"\(esc(resolveDrawioEdgeStyle(edge)))\" edge=\"1\" parent=\"1\" source=\"\(src)\" target=\"\(dst)\">\n          <mxGeometry relative=\"1\" as=\"geometry\" />\n        </mxCell>")
            }

            return """
              <diagram id="\(esc(page.id))" name="\(esc(page.name))">
                <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1800" pageHeight="1100" math="1" shadow="0">
                  <root>
            \(cellLines.joined(separator: "\n"))
                  </root>
                </mxGraphModel>
              </diagram>
            """
        }

        return "<mxfile host=\"AexusNotes\" version=\"32.7.4\" type=\"device\">\n\(diagramBlocks.joined(separator: "\n"))\n</mxfile>"
    }

    /// Applies editable DSL properties without rewriting unaffected Draw.io pages or cells.
    public static func applyingDrawioDSL(_ document: CanvasDSLDocument, to xml: String) throws -> String {
        let existing = try parseDrawioXML(xml)
        var updated = convert(document, to: .diagram)
        if let page = existing.pages.first, existing.pages.count == 1, updated.pages.count == 1,
           updated.pages.first?.id == "page-1", updated.pages.first?.name == "Page-1",
           page.id != "page-1" || page.name != "Page-1" {
            updated.pages = [page]
            for i in updated.nodes.indices { updated.nodes[i].pageId = page.id }
            for i in updated.groups.indices { updated.groups[i].pageId = page.id }
            for i in updated.edges.indices { updated.edges[i].pageId = page.id }
        }

        let defaultPage = existing.pages.first?.id ?? "page-1"
        func recoverIDs<T>(_ values: inout [T], previous: [T], id: KeyPath<T, String>, pageId: KeyPath<T, String?>, cellId: WritableKeyPath<T, String?>) {
            let prior = Dictionary(grouping: previous, by: { $0[keyPath: pageId] ?? defaultPage }).mapValues {
                Dictionary($0.compactMap { c in c[keyPath: cellId].map { (c[keyPath: id], $0) } }, uniquingKeysWith: { first, _ in first })
            }
            for i in values.indices where values[i][keyPath: cellId] == nil {
                values[i][keyPath: cellId] = prior[values[i][keyPath: pageId] ?? defaultPage]?[values[i][keyPath: id]]
            }
        }
        recoverIDs(&updated.nodes, previous: existing.nodes, id: \.id, pageId: \.pageId, cellId: \.cellId)
        recoverIDs(&updated.groups, previous: existing.groups, id: \.id, pageId: \.pageId, cellId: \.cellId)
        recoverIDs(&updated.edges, previous: existing.edges, id: \.id, pageId: \.pageId, cellId: \.cellId)

        let baselineXML = toDrawioXML(existing)
        let desiredXML = toDrawioXML(updated)
        guard baselineXML != desiredXML else { return xml }
        let originalFile = try XMLDocument(xmlString: xml, options: [.nodePreserveWhitespace])
        let baselineFile = try XMLDocument(xmlString: baselineXML, options: [])
        let desiredFile = try XMLDocument(xmlString: desiredXML, options: [])
        guard let original = originalFile.rootElement(), let desired = desiredFile.rootElement() else { return desiredXML }

        let baseline = baselineFile.rootElement()?.elements(forName: "diagram") ?? []
        let originals = original.name == "mxGraphModel" ? [original] : original.elements(forName: "diagram")
        let pageIDs = existing.pages.map(\.id)
        let beforeById = Dictionary(uniqueKeysWithValues: zip(pageIDs, baseline))
        let originalsById = Dictionary(uniqueKeysWithValues: zip(pageIDs, originals))
        let desiredPages = desired.elements(forName: "diagram")

        func byID(_ cells: [XMLNode]) throws -> [String: XMLNode] {
            var indexed: [String: XMLNode] = [:]
            for cell in cells {
                guard let id = resolveCell(in: cell)?.id else { continue }
                guard indexed.updateValue(cell, forKey: id) == nil else {
                    throw DatabaseError.invalidData("Duplicate Aexus Pad cell ID '\(id)' on the same page.")
                }
            }
            return indexed
        }

        var merged: [XMLNode] = []
        for page in desiredPages {
            guard let id = page.attribute(forName: "id")?.stringValue,
                  let newRoot = try extractGraphModel(from: page, options: [.nodePreserveWhitespace])?.elements(forName: "root").first else { continue }
            let cells = newRoot.children ?? []
            let newCells = try byID(cells)
            guard let oldPage = originalsById[id], let previous = beforeById[id] else { merged.append(page); continue }
            if oldPage.name == "diagram", previous.xmlString == page.xmlString { merged.append(oldPage); continue }
            guard let oldModel = try extractGraphModel(from: oldPage, options: [.nodePreserveWhitespace]),
                  let oldRoot = oldModel.elements(forName: "root").first,
                  let previousRoot = try extractGraphModel(from: previous, options: [.nodePreserveWhitespace])?.elements(forName: "root").first else {
                merged.append(page); continue
            }

            let oldProjected = try byID(previousRoot.children ?? [])
            let oldChildren = oldRoot.children ?? []
            let originalIds = Set(oldChildren.compactMap { resolveCell(in: $0)?.id })
            if let duplicate = newCells.keys.first(where: { originalIds.contains($0) && oldProjected[$0] == nil }) {
                throw DatabaseError.invalidData("Aexus Pad cell ID '\(duplicate)' already exists on page '\(id)'.")
            }
            let children = oldChildren.compactMap { cell -> XMLNode? in
                guard let cid = resolveCell(in: cell)?.id, let prior = oldProjected[cid] else { return cell }
                guard let edited = newCells[cid] else { return nil }
                return prior.xmlString == edited.xmlString ? cell : edited
            } + cells.filter { resolveCell(in: $0).map { !originalIds.contains($0.id) } ?? false }
            children.forEach { $0.detach() }
            oldRoot.setChildren(children)

            if oldPage.name == "mxGraphModel" {
                if desiredPages.count == 1, previous.attribute(forName: "name")?.stringValue == page.attribute(forName: "name")?.stringValue {
                    return originalFile.xmlString
                }
                oldModel.detach()
                page.setChildren([oldModel])
                merged.append(page)
            } else {
                if oldModel.parent == nil { oldPage.setChildren([oldModel]) }
                if previous.attribute(forName: "name")?.stringValue != page.attribute(forName: "name")?.stringValue,
                   let name = page.attribute(forName: "name")?.copy() as? XMLNode {
                    oldPage.removeAttribute(forName: "name")
                    oldPage.addAttribute(name)
                }
                merged.append(oldPage)
            }
        }
        let container = original.name == "mxfile" ? original : desired
        let children = (container.children ?? []).filter { $0.name != "diagram" } + merged
        children.forEach { $0.detach() }
        container.setChildren(children)
        return original.name == "mxfile" ? originalFile.xmlString : desiredFile.xmlString
    }

    public static func fromDrawioXML(_ xml: String) -> CanvasDSLDocument {
        (try? parseDrawioXML(xml)) ?? CanvasDSLDocument(kind: .diagram, title: "Untitled Diagram")
    }

    public static func parseDrawioXML(_ xml: String, noteBindings: [DrawioNodeBinding] = []) throws -> CanvasDSLDocument {
        try readDrawioContent(xml, noteBindings: noteBindings).document
    }

    struct ParsedDrawioContent {
        let document: CanvasDSLDocument
        let shapes: [(pageId: String, cellId: String, label: String, noteId: UUID?)]
    }

    private struct RawDrawioVertex {
        let id, parentId, rawLabel, style, pageId: String
        let noteId: UUID?
        let noteTitle, explicitLatex: String?
        var x = 0.0, y = 0.0, w = 180.0, h = 64.0
        var hasGeometry = false
    }

    private struct RawDrawioEdge {
        let id, source, target, label, style, pageId: String
    }

    private static func xmlError(_ message: String) -> NSError {
        NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func nonEmptyAttr(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private static func parseAexusAttrs(_ attr: [String: String]) -> (noteId: UUID?, noteTitle: String?, latex: String?) {
        let noteId = attr["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let noteTitle = nonEmptyAttr(attr["aexusNoteTitle"] ?? attr["aexusLinkedNoteTitle"] ?? attr["data-aexus-note-title"])
        return (noteId, noteTitle, nonEmptyAttr(attr["aexusLatex"]))
    }

    private static func resolveCell(in node: XMLNode) -> (element: XMLElement, cell: XMLElement, id: String)? {
        guard let element = node as? XMLElement else { return nil }
        let cell = element.name == "mxCell" ? element : element.elements(forName: "mxCell").first
        guard let cell, let id = (cell.attribute(forName: "id") ?? element.attribute(forName: "id"))?.stringValue else { return nil }
        return (element, cell, id)
    }

    private static func extractGraphModel(
        from page: XMLElement,
        options: XMLNode.Options = [],
        attach: Bool = false,
        requiring substring: String? = nil
    ) throws -> XMLElement? {
        if page.name == "mxGraphModel" { return page }
        if let embedded = page.elements(forName: "mxGraphModel").first { return embedded }
        guard let payload = page.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              let inflated = inflateDrawioDiagramPayload(payload) else { return nil }
        if let substring, inflated.range(of: substring, options: .caseInsensitive) == nil { return nil }
        guard let graph = try XMLDocument(xmlString: inflated, options: options).rootElement() else { return nil }
        graph.detach()
        if attach { page.setChildren([graph]) }
        return graph
    }

    private static func readRawDrawioXML(
        _ xml: String,
        includesGraphLayout: Bool
    ) throws -> (pages: [DrawioPageSummary], vertices: [RawDrawioVertex], edges: [RawDrawioEdge]) {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { throw xmlError("Empty Aexus Pad XML input.") }

        final class DrawioXMLParserDelegate: NSObject, XMLParserDelegate {
            let includesGraphLayout: Bool
            init(includesGraphLayout: Bool, pageId: String = "page-1") {
                self.includesGraphLayout = includesGraphLayout
                self.currentPageId = pageId
            }

            var rootElementName: String?
            var pages: [DrawioPageSummary] = []
            var pageIds = Set<String>()
            var rawVertices: [RawDrawioVertex] = []
            var rawEdges: [RawDrawioEdge] = []
            var currentPageId: String
            var currentDiagramHasModel = false
            var currentDiagramCharacters = ""
            var compressedDiagrams: [(pageId: String, payload: String)] = []
            var pending: (id: String?, label: String?, noteId: UUID?, noteTitle: String?, latex: String?) = (nil, nil, nil, nil, nil)
            var activeVertexIndex: Int?

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attr: [String: String] = [:]) {
                if rootElementName == nil { rootElementName = elementName }
                switch elementName {
                case "diagram":
                    let n = pages.count + 1
                    var pid = attr["id"].flatMap { $0.isEmpty ? nil : $0 } ?? "page-\(n)"
                    let pname = attr["name"].flatMap { $0.isEmpty ? nil : $0 } ?? "Page-\(n)"
                    while !pageIds.insert(pid).inserted { pid += "_\(n)" }
                    currentPageId = pid; currentDiagramHasModel = false; currentDiagramCharacters = ""
                    pages.append(DrawioPageSummary(id: pid, name: pname, index: pages.count))
                case "mxGraphModel":
                    currentDiagramHasModel = true
                case "UserObject", "object":
                    let a = AexusCanvasDSL.parseAexusAttrs(attr)
                    pending = (attr["id"], attr["label"], a.noteId, a.noteTitle, a.latex)
                case "mxCell":
                    let cid = attr["id"] ?? pending.id ?? ""
                    guard !cid.isEmpty, cid != "0", cid != "1" else { return }
                    let style = attr["style"] ?? ""
                    if attr["vertex"] == "1" {
                        let a = AexusCanvasDSL.parseAexusAttrs(attr)
                        rawVertices.append(RawDrawioVertex(
                            id: cid, parentId: attr["parent"] ?? "1", rawLabel: pending.label ?? attr["value"] ?? "",
                            style: style, pageId: currentPageId,
                            noteId: pending.noteId ?? a.noteId, noteTitle: pending.noteTitle ?? a.noteTitle, explicitLatex: pending.latex ?? a.latex
                        ))
                        activeVertexIndex = rawVertices.count - 1
                    } else if includesGraphLayout, attr["edge"] == "1",
                              let src = attr["source"], let dst = attr["target"], !src.isEmpty, !dst.isEmpty {
                        rawEdges.append(RawDrawioEdge(id: cid, source: src, target: dst, label: pending.label ?? attr["value"] ?? "", style: style, pageId: currentPageId))
                    }
                case "mxGeometry":
                    if includesGraphLayout, let idx = activeVertexIndex, attr["relative"] != "1" {
                        rawVertices[idx].x = Double(attr["x"] ?? "0") ?? 0
                        rawVertices[idx].y = Double(attr["y"] ?? "0") ?? 0
                        rawVertices[idx].w = max(24, Double(attr["width"] ?? "180") ?? 180)
                        rawVertices[idx].h = max(24, Double(attr["height"] ?? "64") ?? 64)
                        rawVertices[idx].hasGeometry = true
                    }
                default: break
                }
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if !currentDiagramHasModel { currentDiagramCharacters.append(string) }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                if elementName == "mxCell" {
                    activeVertexIndex = nil
                } else if elementName == "UserObject" || elementName == "object" {
                    pending = (nil, nil, nil, nil, nil)
                } else if elementName == "diagram" {
                    let payload = currentDiagramCharacters.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !currentDiagramHasModel && !payload.isEmpty { compressedDiagrams.append((currentPageId, payload)) }
                    currentDiagramCharacters = ""
                }
            }
        }

        func runParser(_ xmlData: Data, pageId: String = "page-1", errorMessage: String) throws -> DrawioXMLParserDelegate {
            let delegate = DrawioXMLParserDelegate(includesGraphLayout: includesGraphLayout, pageId: pageId)
            let parser = XMLParser(data: xmlData)
            parser.delegate = delegate
            guard parser.parse() else { throw parser.parserError ?? xmlError(errorMessage) }
            return delegate
        }

        let delegate = try runParser(data, errorMessage: "Invalid Aexus Pad XML syntax.")
        let rootName = delegate.rootElementName?.lowercased() ?? ""
        guard rootName == "mxfile" || rootName == "mxgraphmodel" else {
            throw xmlError("Invalid Aexus Pad XML root element '<\(delegate.rootElementName ?? "")>': expected <mxfile> or <mxGraphModel>.")
        }

        for item in delegate.compressedDiagrams {
            guard let decompressedXML = inflateDrawioDiagramPayload(item.payload),
                  let innerData = decompressedXML.data(using: .utf8) else {
                throw xmlError("Invalid or corrupt compressed <diagram> payload in Aexus Pad XML.")
            }
            let inner = try runParser(innerData, pageId: item.pageId, errorMessage: "Invalid inner <mxGraphModel> XML inside compressed <diagram>.")
            delegate.rawVertices.append(contentsOf: inner.rawVertices)
            delegate.rawEdges.append(contentsOf: inner.rawEdges)
        }

        let finalPages = delegate.pages.isEmpty ? [DrawioPageSummary(id: "page-1", name: "Page-1", index: 0)] : delegate.pages
        return (finalPages, delegate.rawVertices, delegate.rawEdges)
    }

    static func drawioSearchShapes(_ xml: String) throws -> [CanvasSearch.DrawioShape] {
        let parsed = try readRawDrawioXML(xml, includesGraphLayout: false)
        let pageNames = Dictionary(uniqueKeysWithValues: parsed.pages.map { ($0.id, $0.name) })
        var cellsByPage: [String: Set<String>] = [:]
        return parsed.vertices.compactMap { v in
            guard cellsByPage[v.pageId, default: []].insert(v.id).inserted else { return nil }
            return CanvasSearch.DrawioShape(
                pageId: v.pageId, pageName: pageNames[v.pageId] ?? v.pageId, cellId: v.id,
                label: DrawioLabelSanitizer.canvasLabel(from: v.rawLabel, primaryOnly: true), noteId: v.noteId
            )
        }
    }

    static func readDrawioContent(_ xml: String, noteBindings: [DrawioNodeBinding] = []) throws -> ParsedDrawioContent {
        let parsed = try readRawDrawioXML(xml, includesGraphLayout: true)
        var referencedAsParentByPage: [String: Set<String>] = [:]
        for v in parsed.vertices where v.parentId != "0" && v.parentId != "1" {
            referencedAsParentByPage[v.pageId, default: []].insert(v.parentId)
        }

        var usedIds = Set<String>()
        var pageVertexIdMap: [String: [String: String]] = [:]
        var resolvedVertexIds: [String] = []
        resolvedVertexIds.reserveCapacity(parsed.vertices.count)
        for v in parsed.vertices {
            let base = sanitizeIdentifier(v.id)
            var candidate = base
            if !usedIds.insert(candidate).inserted {
                let pageSuffix = sanitizeIdentifier(v.pageId)
                candidate = pageSuffix.isEmpty ? "\(base)_2" : "\(base)_\(pageSuffix)"
                var counter = 2
                while !usedIds.insert(candidate).inserted { candidate = "\(base)_\(counter)"; counter += 1 }
            }
            resolvedVertexIds.append(candidate)
            if pageVertexIdMap[v.pageId]?[v.id] == nil { pageVertexIdMap[v.pageId, default: [:]][v.id] = candidate }
        }

        var groups: [CanvasDSLGroup] = []
        var nodes: [CanvasDSLNode] = []
        let notesByPage = Dictionary(grouping: noteBindings, by: \.pageId).mapValues {
            Dictionary($0.map { ($0.cellId, $0.noteId) }, uniquingKeysWith: { first, _ in first })
        }
        var shapes: [(pageId: String, cellId: String, label: String, noteId: UUID?)] = []

        for (idx, v) in parsed.vertices.enumerated() {
            let resolvedId = resolvedVertexIds[idx]
            let isContainer = referencedAsParentByPage[v.pageId]?.contains(v.id) == true || v.style.contains("swimlane") || v.style.contains("group")
            let parentGroupId: String? = (v.parentId != "0" && v.parentId != "1")
                ? (pageVertexIdMap[v.pageId]?[v.parentId] ?? sanitizeIdentifier(v.parentId)) : nil
            let cleanLabel = DrawioLabelSanitizer.canvasLabel(from: v.rawLabel, primaryOnly: true)
            let noteId = v.noteId ?? notesByPage[v.pageId]?[v.id]
            shapes.append((v.pageId, v.id, cleanLabel, noteId))
            let fill = styleValue("fillColor", in: v.style), stroke = styleValue("strokeColor", in: v.style)
            let frame = v.hasGeometry ? CanvasDSLRect(x: v.x, y: v.y, width: v.w, height: v.h) : nil
            let styleRaw = v.style.isEmpty ? nil : v.style
            let cellId = resolvedId == v.id ? nil : v.id

            if isContainer {
                groups.append(CanvasDSLGroup(
                    id: resolvedId, parentGroupId: parentGroupId, label: cleanLabel.isEmpty ? v.id : cleanLabel,
                    frame: frame, fillHex: fill, strokeHex: stroke, styleRaw: styleRaw, pageId: v.pageId, cellId: cellId
                ))
            } else {
                nodes.append(CanvasDSLNode(
                    id: resolvedId, parentId: parentGroupId, title: cleanLabel.isEmpty ? v.id : cleanLabel,
                    shape: inferDSLShape(fromStyle: v.style), fillHex: fill, strokeHex: stroke,
                    fontColorHex: styleValue("fontColor", in: v.style),
                    equationLatex: v.explicitLatex ?? extractDrawioLatex(from: v.rawLabel),
                    frame: frame, styleRaw: styleRaw, linkedNoteId: noteId,
                    linkedNoteTitle: v.noteTitle ?? (noteId != nil ? cleanLabel : nil), pageId: v.pageId, cellId: cellId
                ))
            }
        }

        let validIds = Set(groups.map(\.id) + nodes.map(\.id))
        var seenEdgeIds = Set<String>()
        var edges: [CanvasDSLEdge] = []
        for (idx, e) in parsed.edges.enumerated() {
            guard let src = pageVertexIdMap[e.pageId]?[e.source], let dst = pageVertexIdMap[e.pageId]?[e.target],
                  validIds.contains(src), validIds.contains(dst) else { continue }
            var eid = sanitizeIdentifier(e.id)
            if eid.isEmpty || !seenEdgeIds.insert(eid).inserted {
                eid = "e\(idx + 1)"
                while !seenEdgeIds.insert(eid).inserted { eid += "_1" }
            }
            edges.append(CanvasDSLEdge(
                id: eid, sourceId: src, targetId: dst,
                label: DrawioLabelSanitizer.canvasLabel(from: e.label, primaryOnly: false),
                colorHex: styleValue("strokeColor", in: e.style), isDashed: styleValue("dashed", in: e.style) == "1",
                arrow: styleValue("endArrow", in: e.style), styleRaw: e.style.isEmpty ? nil : e.style,
                pageId: e.pageId, cellId: eid == e.id ? nil : e.id
            ))
        }

        let document = CanvasDSLDocument(
            version: 1, kind: .diagram, title: parsed.pages.first?.name ?? "Untitled Diagram",
            direction: .LR, nodes: nodes, groups: groups, edges: edges, pages: parsed.pages
        )
        return ParsedDrawioContent(document: document, shapes: shapes)
    }

    static func settingDrawioNote(_ noteId: UUID?, pageId: String, cellId: String, in xml: String) throws -> String {
        let file = try XMLDocument(xmlString: xml, options: [])
        let root = file.rootElement()
        let page = root?.elements(forName: "diagram").enumerated().first {
            ($0.element.attribute(forName: "id")?.stringValue ?? "page-\($0.offset + 1)") == pageId
        }?.element
        let model: XMLElement? = (root?.name == "mxGraphModel" && pageId == "page-1")
            ? root : try page.flatMap { try extractGraphModel(from: $0, attach: true) }

        func attribute(_ name: String, _ value: String) throws -> XMLNode {
            guard let node = XMLNode.attribute(withName: name, stringValue: value) as? XMLNode else {
                throw DatabaseError.invalidData("Could not create Aexus Pad XML attribute '\(name)'.")
            }
            return node
        }

        for node in model?.elements(forName: "root").first?.children ?? [] {
            guard let resolved = resolveCell(in: node),
                  resolved.cell.attribute(forName: "vertex")?.stringValue == "1",
                  resolved.id == cellId else { continue }
            let (element, cell) = (resolved.element, resolved.cell)
            for attr in ["aexusNoteId", "aexusNoteTitle"] {
                cell.removeAttribute(forName: attr)
                element.removeAttribute(forName: attr)
            }
            if let noteId {
                let wrapper: XMLElement
                if element === cell {
                    wrapper = XMLElement(name: "UserObject")
                    wrapper.addAttribute(try attribute("id", cellId))
                    wrapper.addAttribute(try attribute("label", cell.attribute(forName: "value")?.stringValue ?? ""))
                    cell.removeAttribute(forName: "id")
                    cell.removeAttribute(forName: "value")
                    if let parent = cell.parent as? XMLElement {
                        let index = cell.index
                        cell.detach()
                        wrapper.addChild(cell)
                        parent.insertChild(wrapper, at: index)
                    }
                } else {
                    wrapper = element
                }
                wrapper.addAttribute(try attribute("aexusNoteId", noteId.uuidString))
            }
            return file.xmlString
        }
        throw DatabaseError.invalidData("Aexus Pad shape not found on page \(pageId): \(cellId)")
    }

    static func unpackDrawioPagesWithBindings(_ xml: String) -> String {
        guard let file = try? XMLDocument(xmlString: xml, options: []), let root = file.rootElement() else { return xml }
        var changed = false
        for page in root.elements(forName: "diagram") where page.elements(forName: "mxGraphModel").isEmpty {
            if (try? extractGraphModel(from: page, attach: true, requiring: "aexusNoteId")) != nil { changed = true }
        }
        return changed ? file.xmlString : xml
    }

    static func resolveDrawioNodeStyle(_ node: CanvasDSLNode, fontSize: Int = 13) -> String {
        if let explicit = node.styleRaw, !explicit.isEmpty { return explicit }
        let shapePrefix: String
        switch node.shape?.lowercased() {
        case "rect", "rectangle": shapePrefix = "rounded=0;"
        case "capsule": shapePrefix = "rounded=1;arcSize=50;"
        case "ellipse": shapePrefix = "ellipse;"
        case "diamond": shapePrefix = "rhombus;"
        case "hexagon": shapePrefix = "shape=hexagon;perimeter=hexagonPerimeter2;"
        case "cylinder": shapePrefix = "shape=cylinder3;boundedLbl=1;backgroundOutline=1;size=14;"
        case "parallelogram": shapePrefix = "shape=parallelogram;perimeter=parallelogramPerimeter;"
        case "cloud": shapePrefix = "ellipse;shape=cloud;"
        case "actor": shapePrefix = "shape=umlActor;verticalLabelPosition=bottom;verticalAlign=top;"
        case "text": shapePrefix = "text;strokeColor=none;fillColor=none;"
        case "note": shapePrefix = "shape=note;size=15;"
        default: shapePrefix = "rounded=1;arcSize=14;"
        }
        return "\(shapePrefix)whiteSpace=wrap;html=1;fillColor=\(node.fillHex ?? "#EFF6FF");strokeColor=\(node.strokeHex ?? "#2563EB");fontColor=\(node.fontColorHex ?? "#0F172A");strokeWidth=2;fontSize=\(fontSize);fontFamily=PingFang SC;spacing=8;"
    }

    static func resolveDrawioEdgeStyle(_ edge: CanvasDSLEdge) -> String {
        if let explicit = edge.styleRaw, !explicit.isEmpty { return explicit }
        let arrow = edge.arrow ?? "block"
        let endFill = (arrow == "open" || arrow == "none") ? "0" : "1"
        return "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;\(edge.isDashed ? "dashed=1;" : "")strokeColor=\(edge.colorHex ?? "#475569");strokeWidth=2;endArrow=\(arrow);endFill=\(endFill);fontFamily=PingFang SC;"
    }

    private static func inflateDrawioDiagramPayload(_ base64Payload: String) -> String? {
        let compact = base64Payload.components(separatedBy: .whitespacesAndNewlines).joined()
        guard !compact.isEmpty, let compressed = Data(base64Encoded: compact) else { return nil }

        func decompress(_ rawData: Data) -> Data? {
            guard !rawData.isEmpty else { return nil }
            var capacity = max(65_536, rawData.count * 16)
            while capacity <= 8 * 1024 * 1024 {
                var output = Data(count: capacity)
                let decodedCount: Int = rawData.withUnsafeBytes { src in
                    guard let s = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                    return output.withUnsafeMutableBytes { dst in
                        guard let d = dst.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                        return compression_decode_buffer(d, capacity, s, rawData.count, nil, COMPRESSION_ZLIB)
                    }
                }
                if decodedCount > 0 && decodedCount < capacity { return output.prefix(decodedCount) }
                if decodedCount == 0 { return nil }
                capacity *= 2
            }
            return nil
        }

        func tryDecodeXML(_ inflatedData: Data) -> String? {
            guard let raw = String(data: inflatedData, encoding: .utf8) else { return nil }
            let trimmed = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed.hasPrefix("<mxGraphModel") || trimmed.hasPrefix("<root")) ? trimmed : nil
        }

        if let rawInflated = decompress(compressed), let xml = tryDecodeXML(rawInflated) { return xml }

        // Fallback: RFC 1950 zlib wrapper (2-byte CMF/FLG header + raw deflate + 4-byte Adler-32 trailer)
        guard compressed.count > 6 else { return nil }
        let cmf = compressed[compressed.startIndex], flg = compressed[compressed.startIndex + 1]
        guard (cmf & 0x0F) == 8, (UInt16(cmf) * 256 + UInt16(flg)) % 31 == 0, (flg & 0x20) == 0,
              let zlibInflated = decompress(Data(compressed.dropFirst(2).dropLast(4))) else { return nil }
        var s1: UInt32 = 1, s2: UInt32 = 0
        for byte in zlibInflated { s1 = (s1 + UInt32(byte)) % 65521; s2 = (s2 + s1) % 65521 }
        let expectedAdler = compressed.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard ((s2 << 16) | s1) == expectedAdler else { return nil }
        return tryDecodeXML(zlibInflated)
    }

    private static let latexExpressions: [NSRegularExpression] = [
        #"(?is)<hr\b[^>]*>\s*\$\$(.+?)\$\$\s*$"#,
        #"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>\s*\$\$(.+?)\$\$\s*</div>"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static func extractDrawioLatex(from rawLabel: String) -> String? {
        guard rawLabel.utf8.contains(0x24) else { return nil }
        let range = NSRange(location: 0, length: (rawLabel as NSString).length)
        for regex in latexExpressions {
            guard let match = regex.firstMatch(in: rawLabel, range: range), match.numberOfRanges >= 2,
                  let latexRange = Range(match.range(at: 1), in: rawLabel) else { continue }
            let decoded = DrawioLabelSanitizer.decodeHTMLEntities(String(rawLabel[latexRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty { return decoded }
        }
        return nil
    }

    private static func buildDrawioNodeHTMLLabel(_ node: CanvasDSLNode) -> String {
        let escapedTitle = escapeHTMLText(node.title)
        if let latex = node.equationLatex, !latex.isEmpty { return "<b>\(escapedTitle)</b><hr>$$\(escapeHTMLText(latex))$$" }
        return escapedTitle
    }

    private static let dslShapeRules: [(needle: String, shape: String)] = [
        ("cylinder", "cylinder"), ("rhombus", "diamond"), ("hexagon", "hexagon"), ("cloud", "cloud"),
        ("umlActor", "actor"), ("parallelogram", "parallelogram"), ("ellipse", "ellipse")
    ]

    private static func inferDSLShape(fromStyle style: String) -> String? {
        if let match = dslShapeRules.first(where: { style.contains($0.needle) }) { return match.shape }
        if style.hasPrefix("text;") || style.contains(";text;") { return "text" }
        if style.contains("arcSize=50") { return "capsule" }
        if style.contains("rounded=0") { return "rect" }
        if style.contains("rounded=1") { return "roundedRect" }
        return nil
    }

    private static func styleValue(_ key: String, in style: String) -> String? {
        for part in style.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && kv[0] == key {
                let val = String(kv[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty && val != "none" { return val }
            }
        }
        return nil
    }
}
