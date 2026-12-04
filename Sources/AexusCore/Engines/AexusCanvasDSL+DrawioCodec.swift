import Foundation
import CoreGraphics
import Compression

extension AexusCanvasDSL {
    // MARK: - 6. Draw.io XML Bidirectional Codec (Multi-Page, Nested Groups, `aexusNoteId`)

    public static func toDrawioXML(_ doc: CanvasDSLDocument) -> String {
        let diagramDoc = doc.kind == .diagram ? doc : convert(doc, to: .diagram)
        let laidOut = resolveDiagramLayout(diagramDoc)
        let pages = laidOut.pages.isEmpty
            ? [DrawioPageSummary(id: "page-1", name: laidOut.title, index: 0)]
            : laidOut.pages

        let flatNodes = resolvedDiagramNodes(laidOut)
        var diagramBlocks: [String] = []

        for page in pages {
            let pageGroups = laidOut.groups.filter { ($0.pageId ?? pages.first?.id ?? "page-1") == page.id }
            let pageNodes = flatNodes.filter { ($0.pageId ?? pages.first?.id ?? "page-1") == page.id }
            let pageEdges = laidOut.edges.filter { ($0.pageId ?? pages.first?.id ?? "page-1") == page.id }

            var cellLines: [String] = [
                "        <mxCell id=\"0\" />",
                "        <mxCell id=\"1\" parent=\"0\" />"
            ]

            // All frames in laidOut follow the unified parent-relative convention matching Draw.io XML.
            let orderedGroups = topologicalOrderGroups(pageGroups)
            let validGroupIds = Set(pageGroups.map(\.id))
            let vertexCellIDs = Dictionary(
                pageGroups.map { ($0.id, $0.cellId ?? $0.id) } + pageNodes.map { ($0.id, $0.cellId ?? $0.id) },
                uniquingKeysWith: { first, _ in first }
            )

            for group in orderedGroups {
                let rect = group.frame ?? CanvasDSLRect(x: 40, y: 40, width: 360, height: 220)
                let parentAttr = group.parentGroupId.flatMap { vertexCellIDs[$0] } ?? "1"

                let fill = group.fillHex ?? "#F8FAFC"
                let stroke = group.strokeHex ?? "#64748B"
                let style = group.styleRaw ?? "swimlane;whiteSpace=wrap;html=1;rounded=1;arcSize=10;fillColor=\(fill);strokeColor=\(stroke);fontStyle=1;startSize=28;"
                let groupHTMLLabel = escapeHTMLText(group.label)

                cellLines.append(
                    """
                            <mxCell id="\(escapeXMLAttribute(group.cellId ?? group.id))" value="\(escapeXMLAttribute(groupHTMLLabel))" style="\(escapeXMLAttribute(style))" vertex="1" parent="\(escapeXMLAttribute(parentAttr))">
                              <mxGeometry x="\(Int(rect.x.rounded()))" y="\(Int(rect.y.rounded()))" width="\(Int(rect.width.rounded()))" height="\(Int(rect.height.rounded()))" as="geometry" />
                            </mxCell>
                    """
                )
            }

            for node in pageNodes {
                let rect = node.frame ?? CanvasDSLRect(x: 80, y: 80, width: 180, height: 64)
                let parentGroup = node.parentId.flatMap { validGroupIds.contains($0) ? $0 : nil }
                let parentAttr = parentGroup.flatMap { vertexCellIDs[$0] } ?? "1"
                let cellID = node.cellId ?? node.id
                let style = resolveDrawioNodeStyle(node)
                let htmlLabel = buildDrawioNodeHTMLLabel(node)

                if let noteId = node.linkedNoteId {
                    let noteTitleAttr: String = {
                        if let noteTitle = node.linkedNoteTitle, !noteTitle.isEmpty, noteTitle != node.title {
                            return " aexusNoteTitle=\"\(escapeXMLAttribute(noteTitle))\""
                        }
                        return ""
                    }()
                    cellLines.append(
                        """
                                <UserObject label="\(escapeXMLAttribute(htmlLabel))" aexusNoteId="\(noteId.uuidString)"\(noteTitleAttr) id="\(escapeXMLAttribute(cellID))">
                                  <mxCell style="\(escapeXMLAttribute(style))" vertex="1" parent="\(escapeXMLAttribute(parentAttr))">
                                    <mxGeometry x="\(Int(rect.x.rounded()))" y="\(Int(rect.y.rounded()))" width="\(Int(rect.width.rounded()))" height="\(Int(rect.height.rounded()))" as="geometry" />
                                  </mxCell>
                                </UserObject>
                        """
                    )
                } else {
                    cellLines.append(
                        """
                                <mxCell id="\(escapeXMLAttribute(cellID))" value="\(escapeXMLAttribute(htmlLabel))" style="\(escapeXMLAttribute(style))" vertex="1" parent="\(escapeXMLAttribute(parentAttr))">
                                  <mxGeometry x="\(Int(rect.x.rounded()))" y="\(Int(rect.y.rounded()))" width="\(Int(rect.width.rounded()))" height="\(Int(rect.height.rounded()))" as="geometry" />
                                </mxCell>
                        """
                    )
                }
            }

            for edge in pageEdges {
                let style = resolveDrawioEdgeStyle(edge)
                let edgeHTMLLabel = escapeHTMLText(edge.label)
                cellLines.append(
                    """
                            <mxCell id="\(escapeXMLAttribute(edge.cellId ?? edge.id))" value="\(escapeXMLAttribute(edgeHTMLLabel))" style="\(escapeXMLAttribute(style))" edge="1" parent="1" source="\(escapeXMLAttribute(vertexCellIDs[edge.sourceId] ?? edge.sourceId))" target="\(escapeXMLAttribute(vertexCellIDs[edge.targetId] ?? edge.targetId))">
                              <mxGeometry relative="1" as="geometry" />
                            </mxCell>
                    """
                )
            }

            let safePageId = escapeXMLAttribute(page.id)
            let safePageName = escapeXMLAttribute(page.name)
            diagramBlocks.append(
                """
                  <diagram id="\(safePageId)" name="\(safePageName)">
                    <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1800" pageHeight="1100" math="1" shadow="0">
                      <root>
                \(cellLines.joined(separator: "\n"))
                      </root>
                    </mxGraphModel>
                  </diagram>
                """
            )
        }

        return """
        <mxfile host="AexusNotes" version="32.7.4" type="device">
        \(diagramBlocks.joined(separator: "\n"))
        </mxfile>
        """
    }

    /// Applies editable DSL properties without rewriting unaffected Draw.io pages or cells.
    public static func applyingDrawioDSL(_ document: CanvasDSLDocument, to xml: String) throws -> String {
        let existing = try parseDrawioXML(xml)
        var updated = convert(document, to: .diagram)
        if let page = existing.pages.first, existing.pages.count == 1, updated.pages.count == 1,
           updated.pages.first?.id == "page-1", updated.pages.first?.name == "Page-1",
           page.id != "page-1" || page.name != "Page-1" {
            // Older DSL exports omitted the header for single-page diagrams.
            updated.pages = [page]
            for index in updated.nodes.indices { updated.nodes[index].pageId = page.id }
            for index in updated.groups.indices { updated.groups[index].pageId = page.id }
            for index in updated.edges.indices { updated.edges[index].pageId = page.id }
        }

        let defaultPage = existing.pages.first?.id ?? "page-1"
        func recoverIDs<T>(_ values: inout [T], previous: [T], id: KeyPath<T, String>,
                           pageId: KeyPath<T, String?>, cellId: WritableKeyPath<T, String?>) {
            let prior = Dictionary(grouping: previous, by: { $0[keyPath: pageId] ?? defaultPage })
                .mapValues { Dictionary($0.compactMap { cell in cell[keyPath: cellId].map { (cell[keyPath: id], $0) } },
                                       uniquingKeysWith: { first, _ in first }) }
            for index in values.indices where values[index][keyPath: cellId] == nil {
                let value = values[index]
                values[index][keyPath: cellId] = prior[value[keyPath: pageId] ?? defaultPage]?[value[keyPath: id]]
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

        func model(in page: XMLElement) throws -> XMLElement? {
            if page.name == "mxGraphModel" { return page }
            if let embedded = page.elements(forName: "mxGraphModel").first { return embedded }
            guard let payload = page.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let uncompressed = inflateDrawioDiagramPayload(payload) else { return nil }
            let graph = try XMLDocument(xmlString: uncompressed, options: [.nodePreserveWhitespace]).rootElement()
            graph?.detach()
            return graph
        }

        func cellID(_ node: XMLNode) -> String? {
            guard let element = node as? XMLElement else { return nil }
            let cell = element.name == "mxCell" ? element : element.elements(forName: "mxCell").first
            guard let cell else { return nil }
            return (cell.attribute(forName: "id") ?? element.attribute(forName: "id"))?.stringValue
        }

        func byID(_ cells: [XMLNode]) throws -> [String: XMLNode] {
            var indexed: [String: XMLNode] = [:]
            for cell in cells {
                guard let id = cellID(cell) else { continue }
                guard indexed.updateValue(cell, forKey: id) == nil else {
                    throw DatabaseError.invalidData("Duplicate Draw.io cell ID '\(id)' on the same page.")
                }
            }
            return indexed
        }

        var merged: [XMLNode] = []
        for page in desiredPages {
            guard let id = page.attribute(forName: "id")?.stringValue,
                  let newRoot = try model(in: page)?.elements(forName: "root").first else { continue }
            let cells = newRoot.children ?? []
            let newCells = try byID(cells)
            guard let oldPage = originalsById[id], let previous = beforeById[id] else {
                merged.append(page)
                continue
            }
            if oldPage.name == "diagram", previous.xmlString == page.xmlString {
                merged.append(oldPage)
                continue
            }
            guard let oldModel = try model(in: oldPage),
                  let oldRoot = oldModel.elements(forName: "root").first,
                  let previousRoot = try model(in: previous)?.elements(forName: "root").first else {
                merged.append(page)
                continue
            }
            let oldProjected = try byID(previousRoot.children ?? [])
            let oldChildren = oldRoot.children ?? []
            let originalIds = Set(oldChildren.compactMap(cellID))
            if let duplicate = newCells.keys.first(where: { originalIds.contains($0) && oldProjected[$0] == nil }) {
                throw DatabaseError.invalidData("Draw.io cell ID '\(duplicate)' already exists on page '\(id)'.")
            }
            let children = oldChildren.compactMap { cell -> XMLNode? in
                guard let id = cellID(cell), let prior = oldProjected[id] else { return cell }
                guard let edited = newCells[id] else { return nil }
                return prior.xmlString == edited.xmlString ? cell : edited
            } + cells.filter { cellID($0).map { !originalIds.contains($0) } ?? false }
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
        let metadata = (container.children ?? []).filter { $0.name != "diagram" }
        let children = metadata + merged
        children.forEach { $0.detach() }
        container.setChildren(children)
        return original.name == "mxfile" ? originalFile.xmlString : desiredFile.xmlString
    }

    public static func fromDrawioXML(_ xml: String) -> CanvasDSLDocument {
        (try? parseDrawioXML(xml)) ?? CanvasDSLDocument(kind: .diagram, title: "Untitled Diagram")
    }

    public static func parseDrawioXML(
        _ xml: String,
        noteBindings: [DrawioNodeBinding] = []
    ) throws -> CanvasDSLDocument {
        try readDrawioContent(xml, noteBindings: noteBindings).document
    }

    struct ParsedDrawioContent {
        let document: CanvasDSLDocument
        let shapes: [(pageId: String, cellId: String, label: String, noteId: UUID?)]
    }

    private struct RawDrawioVertex {
        let id: String
        let parentId: String
        let rawLabel: String
        let style: String
        let noteId: UUID?
        let noteTitle: String?
        let explicitLatex: String?
        let pageId: String
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        var hasGeometry: Bool
    }

    private struct RawDrawioEdge {
        let id: String
        let source: String
        let target: String
        let label: String
        let style: String
        let pageId: String
    }

    private static func readRawDrawioXML(
        _ xml: String,
        includesGraphLayout: Bool
    ) throws -> (pages: [DrawioPageSummary], vertices: [RawDrawioVertex], edges: [RawDrawioEdge]) {
        guard let data = xml.data(using: .utf8), !data.isEmpty else {
            throw NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Empty Draw.io XML input."
            ])
        }

        final class DrawioXMLParserDelegate: NSObject, XMLParserDelegate {
            let includesGraphLayout: Bool

            init(includesGraphLayout: Bool) {
                self.includesGraphLayout = includesGraphLayout
            }

            var rootElementName: String?
            var pages: [DrawioPageSummary] = []
            var rawVertices: [RawDrawioVertex] = []
            var rawEdges: [RawDrawioEdge] = []

            var currentPageId = "page-1"
            var currentDiagramHasModel = false
            var currentDiagramCharacters = ""
            var compressedDiagrams: [(pageId: String, payload: String)] = []
            var pendingObjectId: String?
            var pendingObjectLabel: String?
            var pendingObjectNoteId: UUID?
            var pendingObjectNoteTitle: String?
            var pendingObjectLatex: String?
            var activeVertexIndex: Int?

            func parser(
                _ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attr: [String: String] = [:]
            ) {
                if rootElementName == nil {
                    rootElementName = elementName
                }
                switch elementName {
                case "diagram":
                    var pid = (attr["id"]?.isEmpty == false ? attr["id"]! : "page-\(pages.count + 1)")
                    let pname = (attr["name"]?.isEmpty == false ? attr["name"]! : "Page-\(pages.count + 1)")
                    while pages.contains(where: { $0.id == pid }) {
                        pid += "_\(pages.count + 1)"
                    }
                    currentPageId = pid
                    currentDiagramHasModel = false
                    currentDiagramCharacters = ""
                    pages.append(DrawioPageSummary(id: pid, name: pname, index: pages.count))
                case "mxGraphModel":
                    currentDiagramHasModel = true
                case "UserObject", "object":
                    pendingObjectId = attr["id"]
                    pendingObjectLabel = attr["label"]
                    pendingObjectNoteId = attr["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    let rawTitle = attr["aexusNoteTitle"] ?? attr["aexusLinkedNoteTitle"] ?? attr["data-aexus-note-title"]
                    pendingObjectNoteTitle = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? rawTitle : nil
                    let rawLatex = attr["aexusLatex"]
                    pendingObjectLatex = rawLatex?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? rawLatex : nil
                case "mxCell":
                    let cid = attr["id"] ?? pendingObjectId ?? ""
                    guard !cid.isEmpty, cid != "0", cid != "1" else { return }
                    let style = attr["style"] ?? ""
                    let parent = attr["parent"] ?? "1"
                    if attr["vertex"] == "1" {
                        let rawLabel = pendingObjectLabel ?? attr["value"] ?? ""
                        let noteId = pendingObjectNoteId ?? attr["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        let cellTitle = attr["aexusNoteTitle"] ?? attr["aexusLinkedNoteTitle"] ?? attr["data-aexus-note-title"]
                        let noteTitle = pendingObjectNoteTitle ?? (cellTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? cellTitle : nil)
                        let cellLatex = attr["aexusLatex"]
                        let explicitLatex = pendingObjectLatex ?? (cellLatex?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? cellLatex : nil)
                        rawVertices.append(RawDrawioVertex(
                            id: cid,
                            parentId: parent,
                            rawLabel: rawLabel,
                            style: style,
                            noteId: noteId,
                            noteTitle: noteTitle,
                            explicitLatex: explicitLatex,
                            pageId: currentPageId,
                            x: 0,
                            y: 0,
                            w: 180,
                            h: 64,
                            hasGeometry: false
                        ))
                        activeVertexIndex = rawVertices.count - 1
                    } else if includesGraphLayout && attr["edge"] == "1" {
                        if let src = attr["source"], let dst = attr["target"], !src.isEmpty, !dst.isEmpty {
                            let lbl = pendingObjectLabel ?? attr["value"] ?? ""
                            rawEdges.append(RawDrawioEdge(
                                id: cid,
                                source: src,
                                target: dst,
                                label: lbl,
                                style: style,
                                pageId: currentPageId
                            ))
                        }
                    }
                case "mxGeometry":
                    if includesGraphLayout, let idx = activeVertexIndex, attr["relative"] != "1" {
                        rawVertices[idx].x = Double(attr["x"] ?? "0") ?? 0
                        rawVertices[idx].y = Double(attr["y"] ?? "0") ?? 0
                        rawVertices[idx].w = max(24, Double(attr["width"] ?? "180") ?? 180)
                        rawVertices[idx].h = max(24, Double(attr["height"] ?? "64") ?? 64)
                        rawVertices[idx].hasGeometry = true
                    }
                default:
                    break
                }
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if !currentDiagramHasModel {
                    currentDiagramCharacters.append(string)
                }
            }

            func parser(
                _ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?
            ) {
                if elementName == "mxCell" {
                    activeVertexIndex = nil
                } else if elementName == "UserObject" || elementName == "object" {
                    pendingObjectId = nil
                    pendingObjectLabel = nil
                    pendingObjectNoteId = nil
                    pendingObjectNoteTitle = nil
                    pendingObjectLatex = nil
                } else if elementName == "diagram" {
                    let payload = currentDiagramCharacters.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !currentDiagramHasModel && !payload.isEmpty {
                        compressedDiagrams.append((pageId: currentPageId, payload: payload))
                    }
                    currentDiagramCharacters = ""
                }
            }
        }

        let delegate = DrawioXMLParserDelegate(includesGraphLayout: includesGraphLayout)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw parser.parserError ?? NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Draw.io XML syntax."
            ])
        }
        let rootName = delegate.rootElementName?.lowercased() ?? ""
        guard rootName == "mxfile" || rootName == "mxgraphmodel" else {
            throw NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Invalid Draw.io XML root element '<\(delegate.rootElementName ?? "")>': expected <mxfile> or <mxGraphModel>."
            ])
        }

        // Decompress any base64/deflate-compressed <diagram> payloads if present
        for item in delegate.compressedDiagrams {
            guard let decompressedXML = inflateDrawioDiagramPayload(item.payload),
                  let innerData = decompressedXML.data(using: .utf8) else {
                throw NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid or corrupt compressed <diagram> payload in Draw.io XML."
                ])
            }
            let innerDelegate = DrawioXMLParserDelegate(includesGraphLayout: includesGraphLayout)
            innerDelegate.currentPageId = item.pageId
            let innerParser = XMLParser(data: innerData)
            innerParser.delegate = innerDelegate
            guard innerParser.parse() else {
                throw innerParser.parserError ?? NSError(domain: "AexusCanvasDSL", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid inner <mxGraphModel> XML inside compressed <diagram>."
                ])
            }
            delegate.rawVertices.append(contentsOf: innerDelegate.rawVertices)
            delegate.rawEdges.append(contentsOf: innerDelegate.rawEdges)
        }

        let finalPages = delegate.pages.isEmpty
            ? [DrawioPageSummary(id: "page-1", name: "Page-1", index: 0)]
            : delegate.pages

        return (finalPages, delegate.rawVertices, delegate.rawEdges)
    }

    static func drawioSearchShapes(_ xml: String) throws -> [CanvasSearch.DrawioShape] {
        let parsed = try readRawDrawioXML(xml, includesGraphLayout: false)
        let pageNames = Dictionary(uniqueKeysWithValues: parsed.pages.map { ($0.id, $0.name) })
        var cellsByPage: [String: Set<String>] = [:]
        return parsed.vertices.compactMap { vertex in
            guard cellsByPage[vertex.pageId, default: []].insert(vertex.id).inserted else { return nil }
            return CanvasSearch.DrawioShape(
                pageId: vertex.pageId,
                pageName: pageNames[vertex.pageId] ?? vertex.pageId,
                cellId: vertex.id,
                label: decodeDrawioLabel(vertex.rawLabel, style: vertex.style, primaryOnly: true),
                noteId: vertex.noteId
            )
        }
    }

    static func readDrawioContent(
        _ xml: String,
        noteBindings: [DrawioNodeBinding] = []
    ) throws -> ParsedDrawioContent {
        let parsed = try readRawDrawioXML(xml, includesGraphLayout: true)

        // Identify container groups per page: any vertex that is referenced as parentId by another vertex,
        // or explicitly styled as swimlane / group.
        var referencedAsParentByPage: [String: Set<String>] = [:]
        for v in parsed.vertices where v.parentId != "0" && v.parentId != "1" {
            referencedAsParentByPage[v.pageId, default: []].insert(v.parentId)
        }

        // Pass 1: Disambiguate colliding vertex & group IDs across <diagram> pages and sanitizeIdentifier collisions
        var usedVertexOrGroupIds = Set<String>()
        var pageVertexIdMap: [String: [String: String]] = [:]
        var resolvedVertexIds: [String] = []
        resolvedVertexIds.reserveCapacity(parsed.vertices.count)

        for v in parsed.vertices {
            let base = sanitizeIdentifier(v.id)
            var candidate = base
            if !usedVertexOrGroupIds.insert(candidate).inserted {
                let pageSuffix = sanitizeIdentifier(v.pageId)
                candidate = pageSuffix.isEmpty ? "\(base)_2" : "\(base)_\(pageSuffix)"
                var counter = 2
                while !usedVertexOrGroupIds.insert(candidate).inserted {
                    candidate = "\(base)_\(counter)"
                    counter += 1
                }
            }
            resolvedVertexIds.append(candidate)
            if pageVertexIdMap[v.pageId]?[v.id] == nil {
                pageVertexIdMap[v.pageId, default: [:]][v.id] = candidate
            }
        }

        // Pass 2: Construct groups & nodes with consistent per-page resolved parent IDs
        var groups: [CanvasDSLGroup] = []
        var nodes: [CanvasDSLNode] = []
        let notesByPage = Dictionary(grouping: noteBindings, by: \.pageId).mapValues {
            Dictionary($0.map { ($0.cellId, $0.noteId) }, uniquingKeysWith: { first, _ in first })
        }
        var shapes: [(pageId: String, cellId: String, label: String, noteId: UUID?)] = []

        for (idx, v) in parsed.vertices.enumerated() {
            let resolvedId = resolvedVertexIds[idx]
            let isContainer = referencedAsParentByPage[v.pageId]?.contains(v.id) == true
                || v.style.contains("swimlane")
                || v.style.contains("group")
            let parentGroupId: String? = (v.parentId != "0" && v.parentId != "1")
                ? (pageVertexIdMap[v.pageId]?[v.parentId] ?? sanitizeIdentifier(v.parentId))
                : nil
            let cleanLabel = decodeDrawioLabel(v.rawLabel, style: v.style, primaryOnly: true)
            let noteId = v.noteId ?? notesByPage[v.pageId]?[v.id]
            shapes.append((v.pageId, v.id, cleanLabel, noteId))
            let extractedLatex = v.explicitLatex ?? extractDrawioLatex(from: v.rawLabel)
            let fill = styleValue("fillColor", in: v.style)
            let stroke = styleValue("strokeColor", in: v.style)
            let fontColor = styleValue("fontColor", in: v.style)
            let frame: CanvasDSLRect? = v.hasGeometry ? CanvasDSLRect(x: v.x, y: v.y, width: v.w, height: v.h) : nil

            if isContainer {
                groups.append(CanvasDSLGroup(
                    id: resolvedId,
                    parentGroupId: parentGroupId,
                    label: cleanLabel.isEmpty ? v.id : cleanLabel,
                    frame: frame,
                    fillHex: fill,
                    strokeHex: stroke,
                    styleRaw: v.style.isEmpty ? nil : v.style,
                    pageId: v.pageId,
                    cellId: resolvedId == v.id ? nil : v.id
                ))
            } else {
                let shape = inferDSLShape(fromStyle: v.style)
                nodes.append(CanvasDSLNode(
                    id: resolvedId,
                    parentId: parentGroupId,
                    title: cleanLabel.isEmpty ? v.id : cleanLabel,
                    shape: shape,
                    fillHex: fill,
                    strokeHex: stroke,
                    fontColorHex: fontColor,
                    equationLatex: extractedLatex,
                    frame: frame,
                    styleRaw: v.style.isEmpty ? nil : v.style,
                    linkedNoteId: noteId,
                    linkedNoteTitle: v.noteTitle ?? (noteId != nil ? cleanLabel : nil),
                    pageId: v.pageId,
                    cellId: resolvedId == v.id ? nil : v.id
                ))
            }
        }

        let validNodeOrGroupIds = Set(groups.map(\.id) + nodes.map(\.id))
        var seenEdgeIds = Set<String>()
        var edges: [CanvasDSLEdge] = []
        for (idx, e) in parsed.edges.enumerated() {
            guard let src = pageVertexIdMap[e.pageId]?[e.source],
                  let dst = pageVertexIdMap[e.pageId]?[e.target],
                  validNodeOrGroupIds.contains(src),
                  validNodeOrGroupIds.contains(dst) else { continue }
            var eid = sanitizeIdentifier(e.id)
            if eid.isEmpty || !seenEdgeIds.insert(eid).inserted {
                eid = "e\(idx + 1)"
                while !seenEdgeIds.insert(eid).inserted {
                    eid += "_1"
                }
            }
            let dashed = styleValue("dashed", in: e.style) == "1"
            let arrow = styleValue("endArrow", in: e.style)
            let color = styleValue("strokeColor", in: e.style)
            edges.append(CanvasDSLEdge(
                id: eid,
                sourceId: src,
                targetId: dst,
                label: decodeDrawioLabel(e.label, style: e.style, primaryOnly: false),
                colorHex: color,
                isDashed: dashed,
                arrow: arrow,
                styleRaw: e.style.isEmpty ? nil : e.style,
                pageId: e.pageId,
                cellId: eid == e.id ? nil : e.id
            ))
        }

        let inferredTitle = parsed.pages.first?.name ?? "Untitled Diagram"
        let document = CanvasDSLDocument(
            version: 1,
            kind: .diagram,
            title: inferredTitle,
            direction: .LR,
            nodes: nodes,
            groups: groups,
            edges: edges,
            pages: parsed.pages
        )
        return ParsedDrawioContent(document: document, shapes: shapes)
    }

    static func settingDrawioNote(
        _ noteId: UUID?,
        pageId: String,
        cellId: String,
        in xml: String
    ) throws -> String {
        let file = try XMLDocument(xmlString: xml, options: [])
        let root = file.rootElement()
        let page = root?.elements(forName: "diagram").enumerated().first {
            ($0.element.attribute(forName: "id")?.stringValue ?? "page-\($0.offset + 1)") == pageId
        }?.element
        let model: XMLElement?
        if root?.name == "mxGraphModel" && pageId == "page-1" {
            model = root
        } else if let page, let graph = page.elements(forName: "mxGraphModel").first {
            model = graph
        } else if let page, let payload = page.stringValue,
                  let inflated = inflateDrawioDiagramPayload(payload.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let graph = try XMLDocument(xmlString: inflated, options: []).rootElement() {
            graph.detach()
            page.setChildren([graph])
            model = graph
        } else {
            model = nil
        }

        let objects = model?.elements(forName: "root").first?.children ?? []
        for case let element as XMLElement in objects {
            let cell = element.name == "mxCell" ? element : element.elements(forName: "mxCell").first
            guard let cell,
                  cell.attribute(forName: "vertex")?.stringValue == "1",
                  (cell.attribute(forName: "id") ?? element.attribute(forName: "id"))?.stringValue == cellId else { continue }
            cell.removeAttribute(forName: "aexusNoteId")
            cell.removeAttribute(forName: "aexusNoteTitle")
            element.removeAttribute(forName: "aexusNoteId")
            element.removeAttribute(forName: "aexusNoteTitle")
            if let noteId {
                let wrapper: XMLElement
                if element === cell {
                    wrapper = XMLElement(name: "UserObject")
                    wrapper.addAttribute(XMLNode.attribute(withName: "id", stringValue: cellId) as! XMLNode)
                    wrapper.addAttribute(XMLNode.attribute(withName: "label", stringValue: cell.attribute(forName: "value")?.stringValue ?? "") as! XMLNode)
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
                wrapper.addAttribute(XMLNode.attribute(withName: "aexusNoteId", stringValue: noteId.uuidString) as! XMLNode)
            }
            return file.xmlString
        }
        throw DatabaseError.invalidData("Draw.io shape not found on page \(pageId): \(cellId)")
    }

    static func unpackDrawioPagesWithBindings(_ xml: String) -> String {
        guard let file = try? XMLDocument(xmlString: xml, options: []),
              let root = file.rootElement() else { return xml }
        var changed = false
        for page in root.elements(forName: "diagram") where page.elements(forName: "mxGraphModel").isEmpty {
            guard let payload = page.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let inflated = inflateDrawioDiagramPayload(payload),
                  inflated.range(of: "aexusNoteId", options: .caseInsensitive) != nil,
                  let model = (try? XMLDocument(xmlString: inflated, options: []))?.rootElement() else { continue }
            model.detach()
            page.setChildren([model])
            changed = true
        }
        return changed ? file.xmlString : xml
    }

    static func resolveDrawioNodeStyle(_ node: CanvasDSLNode, fontSize: Int = 13) -> String {
        if let explicit = node.styleRaw, !explicit.isEmpty {
            return explicit
        }
        let fill = node.fillHex ?? "#EFF6FF"
        let stroke = node.strokeHex ?? "#2563EB"
        let font = node.fontColorHex ?? "#0F172A"
        let shapePrefix: String
        switch node.shape?.lowercased() {
        case "rect", "rectangle":
            shapePrefix = "rounded=0;"
        case "capsule":
            shapePrefix = "rounded=1;arcSize=50;"
        case "ellipse":
            shapePrefix = "ellipse;"
        case "diamond":
            shapePrefix = "rhombus;"
        case "hexagon":
            shapePrefix = "shape=hexagon;perimeter=hexagonPerimeter2;"
        case "cylinder":
            shapePrefix = "shape=cylinder3;boundedLbl=1;backgroundOutline=1;size=14;"
        case "parallelogram":
            shapePrefix = "shape=parallelogram;perimeter=parallelogramPerimeter;"
        case "cloud":
            shapePrefix = "ellipse;shape=cloud;"
        case "actor":
            shapePrefix = "shape=umlActor;verticalLabelPosition=bottom;verticalAlign=top;"
        case "text":
            shapePrefix = "text;strokeColor=none;fillColor=none;"
        case "note":
            shapePrefix = "shape=note;size=15;"
        default:
            shapePrefix = "rounded=1;arcSize=14;"
        }
        return "\(shapePrefix)whiteSpace=wrap;html=1;fillColor=\(fill);strokeColor=\(stroke);fontColor=\(font);strokeWidth=2;fontSize=\(fontSize);fontFamily=PingFang SC;spacing=8;"
    }

    static func resolveDrawioEdgeStyle(_ edge: CanvasDSLEdge) -> String {
        if let explicit = edge.styleRaw, !explicit.isEmpty {
            return explicit
        }
        let stroke = edge.colorHex ?? "#475569"
        let dashed = edge.isDashed ? "dashed=1;" : ""
        let arrow = edge.arrow ?? "block"
        let endFill = (arrow == "open" || arrow == "none") ? "0" : "1"
        return "edgeStyle=orthogonalEdgeStyle;rounded=1;orthogonalLoop=1;jettySize=auto;html=1;\(dashed)strokeColor=\(stroke);strokeWidth=2;endArrow=\(arrow);endFill=\(endFill);fontFamily=PingFang SC;"
    }

    private static func decodeDrawioLabel(_ rawLabel: String, style: String, primaryOnly: Bool) -> String {
        guard !rawLabel.isEmpty else { return "" }
        var working = rawLabel

        if primaryOnly {
            if let specRegex = try? NSRegularExpression(
                pattern: #"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>.*?</div>"#
            ) {
                let range = NSRange(working.startIndex..<working.endIndex, in: working)
                working = specRegex.stringByReplacingMatches(in: working, range: range, withTemplate: "")
            }
            if let legacyHrRegex = try? NSRegularExpression(pattern: #"(?is)<hr\b[^>]*>\s*\$\$.*$"#) {
                let range = NSRange(working.startIndex..<working.endIndex, in: working)
                working = legacyHrRegex.stringByReplacingMatches(in: working, range: range, withTemplate: "")
            }
        }

        let blockBreakPattern = #"(?i)<\s*(br\s*/?|hr\b[^>]*/?|/div|/p|/li|/tr|/h[1-6])\s*>"#
        if let regex = try? NSRegularExpression(pattern: blockBreakPattern) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: " ")
        }

        // Only strip known Draw.io HTML formatting tags so literal <Tag> or `< y && y >` text is preserved
        let htmlTagPattern = #"(?is)</?(?:br|hr|div|span|b|strong|i|em|u|s|strike|sub|sup|p|font|ul|ol|li|table|thead|tbody|tr|td|th|h[1-6]|pre|code|blockquote|a|img|small|big|center)\b[^>]*>"#
        if let tagRegex = try? NSRegularExpression(pattern: htmlTagPattern) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = tagRegex.stringByReplacingMatches(in: working, range: range, withTemplate: "")
        }

        working = DrawioLabelSanitizer.decodeHTMLEntities(working)
        let collapsed = working
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func inflateDrawioDiagramPayload(_ base64Payload: String) -> String? {
        let compact = base64Payload
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard !compact.isEmpty, let compressed = Data(base64Encoded: compact) else {
            return nil
        }

        func decompress(_ rawData: Data) -> Data? {
            guard !rawData.isEmpty else { return nil }
            var capacity = max(65_536, rawData.count * 16)
            let maxCapacity = 8 * 1024 * 1024
            while capacity <= maxCapacity {
                var output = Data(count: capacity)
                let decodedCount: Int = rawData.withUnsafeBytes { srcPtr in
                    guard let srcBase = srcPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                    return output.withUnsafeMutableBytes { dstPtr in
                        guard let dstBase = dstPtr.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                        return compression_decode_buffer(dstBase, capacity, srcBase, rawData.count, nil, COMPRESSION_ZLIB)
                    }
                }
                if decodedCount > 0 && decodedCount < capacity {
                    return output.prefix(decodedCount)
                }
                if decodedCount == 0 {
                    return nil
                }
                capacity *= 2
            }
            return nil
        }

        func tryDecodeXML(_ inflatedData: Data) -> String? {
            guard let rawString = String(data: inflatedData, encoding: .utf8) else {
                return nil
            }
            let decoded = rawString.removingPercentEncoding ?? rawString
            let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("<mxGraphModel") || trimmed.hasPrefix("<root") else {
                return nil
            }
            return trimmed
        }

        func adler32(_ data: Data) -> UInt32 {
            let mod: UInt32 = 65521
            var s1: UInt32 = 1
            var s2: UInt32 = 0
            for byte in data {
                s1 = (s1 + UInt32(byte)) % mod
                s2 = (s2 + s1) % mod
            }
            return (s2 << 16) | s1
        }

        // 1. Try raw deflate first (Draw.io standard)
        if let rawInflated = decompress(compressed), let xml = tryDecodeXML(rawInflated) {
            return xml
        }

        // 2. Fallback: RFC 1950 zlib wrapper (2-byte CMF/FLG header + raw deflate + 4-byte Adler-32 trailer)
        guard compressed.count > 6 else { return nil }
        let cmf = compressed[compressed.startIndex]
        let flg = compressed[compressed.startIndex + 1]
        guard (cmf & 0x0F) == 8,
              (UInt16(cmf) * 256 + UInt16(flg)) % 31 == 0,
              (flg & 0x20) == 0 else {
            return nil
        }
        let deflateBody = Data(compressed.dropFirst(2).dropLast(4))
        guard let zlibInflated = decompress(deflateBody) else {
            return nil
        }
        let expectedAdler = compressed.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard adler32(zlibInflated) == expectedAdler else {
            return nil
        }
        return tryDecodeXML(zlibInflated)
    }

    private static func extractDrawioLatex(from rawLabel: String) -> String? {
        guard !rawLabel.isEmpty else { return nil }
        let patterns = [
            #"(?is)<hr\b[^>]*>\s*\$\$(.+?)\$\$\s*$"#,
            #"(?is)<div[^>]*\bdata-aexus-spec\s*=\s*["']1["'][^>]*>\s*\$\$(.+?)\$\$\s*</div>"#
        ]
        let ns = rawLabel as NSString
        let range = NSRange(location: 0, length: ns.length)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: rawLabel, range: range),
                  match.numberOfRanges >= 2,
                  let latexRange = Range(match.range(at: 1), in: rawLabel) else {
                continue
            }
            let decoded = DrawioLabelSanitizer.decodeHTMLEntities(String(rawLabel[latexRange]))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty {
                return decoded
            }
        }
        return nil
    }

    private static func buildDrawioNodeHTMLLabel(_ node: CanvasDSLNode) -> String {
        let escapedTitle = escapeHTMLText(node.title)
        if let latex = node.equationLatex, !latex.isEmpty {
            return "<b>\(escapedTitle)</b><hr>$$\(escapeHTMLText(latex))$$"
        }
        return escapedTitle
    }

    private static func inferDSLShape(fromStyle style: String) -> String? {
        if style.contains("cylinder") { return "cylinder" }
        if style.contains("rhombus") { return "diamond" }
        if style.contains("hexagon") { return "hexagon" }
        if style.contains("cloud") { return "cloud" }
        if style.contains("umlActor") { return "actor" }
        if style.contains("parallelogram") { return "parallelogram" }
        if style.contains("ellipse") { return "ellipse" }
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
