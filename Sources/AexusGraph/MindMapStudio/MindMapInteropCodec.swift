import Foundation
import CoreGraphics
import AexusCore

// MARK: - Native XMind (.xmind ZIP), OPML 2.0 (.opml), Markdown Outline (.md), Draw.io (.drawio) & Note Interop Codec

public enum MindMapInteropError: Error, LocalizedError, Sendable {
    case unsupportedOrCorruptedWorkbook

    public var errorDescription: String? {
        L10n.t("无法解析所提供的思维导图工作簿数据。", "Unable to parse mind map workbook from the provided data.")
    }
}

public enum MindMapInteropCodec {

    /// Unified auto-detecting workbook importer used by `AppState` drag/open file routing (`.xmind`, `.opml`, `.md`).
    public static func importWorkbook(from data: Data, filename: String = "Imported Mind Map") throws -> MindMapDocument {
        let nsName = filename as NSString
        let ext = nsName.pathExtension.lowercased()
        let baseTitle = nsName.deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = baseTitle.isEmpty ? "Imported Mind Map" : baseTitle

        if ext == "xmind" {
            if let doc = importXmindData(data, fallbackTitle: fallback) {
                return doc
            }
            throw MindMapInteropError.unsupportedOrCorruptedWorkbook
        }
        if ext == "drawio" {
            if let xml = String(data: data, encoding: .utf8) {
                return try importDrawio(xml, title: fallback)
            }
            throw MindMapInteropError.unsupportedOrCorruptedWorkbook
        }
        if ext == "opml" || ext == "xml" {
            if let str = String(data: data, encoding: .utf8) {
                if str.contains("<mxfile") || str.contains("<mxGraphModel") {
                    return try importDrawio(str, title: fallback)
                }
                if let doc = importOPML(str, fallbackTitle: fallback) {
                    return doc
                }
            }
            throw MindMapInteropError.unsupportedOrCorruptedWorkbook
        }
        if let doc = importXmindData(data, fallbackTitle: fallback) {
            return doc
        }
        if let str = String(data: data, encoding: .utf8) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("<") {
                if trimmed.contains("<mxfile") || trimmed.contains("<mxGraphModel") {
                    return try importDrawio(str, title: fallback)
                }
                if let opmlDoc = importOPML(str, fallbackTitle: fallback) {
                    return opmlDoc
                }
            }
            if !trimmed.isEmpty {
                return importMarkdownOutline(str, fallbackTitle: fallback)
            }
        }
        throw MindMapInteropError.unsupportedOrCorruptedWorkbook
    }

    private static func importDrawio(_ xml: String, title: String) throws -> MindMapDocument {
        var canvas = try AexusCanvasDSL.parseDrawioXML(xml)
        canvas.title = title
        return AexusCanvasDSL.toMindMapDocument(canvas)
    }

    private static let xmindStudySourceProvider = "com.aexus.notes.study-source"

    // MARK: - 1. Official `.xmind` (Zen/2024 JSON-in-ZIP) Export & Import

    public static func exportXmindData(document: MindMapDocument) -> Data? {
        let sheetId = document.id.uuidString.lowercased()
        let structureClass = xmindStructureClass(for: document.structure)

        func serializeTopic(_ node: MindMapNodeModel) -> [String: Any] {
            var dict: [String: Any] = [
                "id": node.id.uuidString.lowercased(),
                "title": node.displayTitle
            ]
            if node.id == document.rootNodeId {
                dict["structureClass"] = structureClass
            }
            if !node.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dict["notes"] = ["plain": ["content": node.noteText]]
            }
            if let noteId = node.linkedNoteId {
                dict["href"] = AexusEntityURI(kind: .note, entityId: noteId).urlString
            } else if let hyperlink = node.hyperlinkURL {
                dict["href"] = hyperlink
            }
            let studyDocumentId = node.linkedStudyDocumentId ?? document.linkedStudyDocId
            let studySource: AexusEntityURI?
            if let excerptId = node.linkedStudyExcerptId {
                studySource = studyDocumentId.map {
                    AexusEntityURI(kind: .studyDocument, entityId: $0, subId: excerptId.uuidString, pageIndex: node.sourcePageIndex)
                } ?? AexusEntityURI(kind: .studyExcerpt, entityId: excerptId, pageIndex: node.sourcePageIndex)
            } else if node.id == document.rootNodeId, let studyDocumentId {
                studySource = AexusEntityURI(kind: .studyDocument, entityId: studyDocumentId)
            } else {
                studySource = nil
            }
            if let studySource {
                if dict["href"] == nil {
                    dict["href"] = studySource.urlString
                } else {
                    dict["extensions"] = [["provider": xmindStudySourceProvider, "content": studySource.urlString]]
                }
            }
            if !node.labels.isEmpty {
                dict["labels"] = node.labels
            }
            if let marker = node.marker, let xmMarker = XmindTopicMarker(rawValue: marker.rawValue) {
                dict["markers"] = [["markerId": XmindWorkbookInterop.xmindMarkerId(for: xmMarker)]]
            }
            if node.isCollapsed {
                dict["branch"] = "folded"
            }

            let kids = document.children(of: node.id)
            var childrenObj: [String: Any] = [:]
            if !kids.isEmpty {
                childrenObj["attached"] = kids.map(serializeTopic)
            }
            if node.id == document.rootNodeId {
                let floating = document.floatingTopics
                if !floating.isEmpty {
                    childrenObj["detached"] = floating.map { fl in
                        var fDict = serializeTopic(fl)
                        if let pos = fl.floatingPosition {
                            fDict["position"] = ["x": pos.x, "y": pos.y]
                        }
                        return fDict
                    }
                }
            }
            if let callout = node.calloutText, !callout.isEmpty {
                childrenObj["callout"] = [["id": UUID().uuidString.lowercased(), "title": callout]]
            }
            if let summary = document.annotations.summaries.first(where: { $0.parentNodeId == node.id }) {
                childrenObj["summary"] = [["id": summary.id.uuidString.lowercased(), "title": summary.title]]
            }
            if !childrenObj.isEmpty {
                dict["children"] = childrenObj
            }
            if let boundary = document.annotations.boundaries.first(where: { $0.rootNodeId == node.id }) {
                dict["boundaries"] = [[
                    "id": boundary.id.uuidString.lowercased(),
                    "title": boundary.title,
                    "range": "(0,\(max(0, kids.count - 1)))"
                ]]
            }
            return dict
        }

        guard let rootNode = document.rootNode else { return nil }
        let relationshipsJSON: [[String: Any]] = document.annotations.relationships.map { rel in
            [
                "id": rel.id.uuidString.lowercased(),
                "end1Id": rel.sourceNodeId.uuidString.lowercased(),
                "end2Id": rel.targetNodeId.uuidString.lowercased(),
                "title": rel.label
            ]
        }

        let sheetObj: [String: Any] = [
            "id": sheetId,
            "class": "sheet",
            "title": document.title,
            "rootTopic": serializeTopic(rootNode),
            "relationships": relationshipsJSON
        ]

        guard let contentData = try? JSONSerialization.data(withJSONObject: [sheetObj], options: [.prettyPrinted]) else {
            return nil
        }

        let metadataData = (try? JSONSerialization.data(withJSONObject: [
            "creator": ["name": "Aexus-Note", "version": "2.0"],
            "activeSheetId": sheetId
        ])) ?? Data("{}".utf8)

        let manifestData = (try? JSONSerialization.data(withJSONObject: [
            "file-entries": [
                "content.json": [:],
                "metadata.json": [:]
            ]
        ])) ?? Data("{}".utf8)

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("aexus-mm-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try contentData.write(to: tempDir.appendingPathComponent("content.json"))
            try metadataData.write(to: tempDir.appendingPathComponent("metadata.json"))
            try manifestData.write(to: tempDir.appendingPathComponent("manifest.json"))

            let zipOut = tempDir.appendingPathComponent("workbook.xmind")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.currentDirectoryURL = tempDir
            proc.arguments = ["-q", "-X", zipOut.path, "content.json", "metadata.json", "manifest.json"]
            try proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0, let zipped = try? Data(contentsOf: zipOut) {
                return zipped
            }
            return nil
        } catch {
            return nil
        }
    }

    public static func importXmindData(_ data: Data, fallbackTitle: String = "Imported Mind Map") -> MindMapDocument? {
        if let jsonData = extractXmindContentJSON(from: data),
           let directDoc = parseRichXmindContentJSON(jsonData, fallbackTitle: fallbackTitle) {
            return directDoc
        }
        guard let wb = XmindWorkbookInterop.importXmindArchive(data: data)
            ?? XmindWorkbookInterop.parseXmindContentJSON(data) else { return nil }
        return convertImportedWorkbook(wb, structure: .mindMap, fallbackTitle: fallbackTitle)
    }

    private static func parseRichXmindContentJSON(_ jsonData: Data, fallbackTitle: String) -> MindMapDocument? {
        guard let sheets = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]],
              let firstSheet = sheets.first,
              let rootDict = firstSheet["rootTopic"] as? [String: Any] else {
            return nil
        }

        let now = Date()
        let detectedStructure = (rootDict["structureClass"] as? String).map(MindMapStructure.fromRaw) ?? .mindMap
        var nodes: [MindMapNodeModel] = []
        var sourceIdToUUID: [String: UUID] = [:]
        var boundaries: [MindMapBoundary] = []
        var summaries: [MindMapSummary] = []

        func parseTopicDict(_ dict: [String: Any], parentId: UUID?, sortOrder: Int, isDetached: Bool) -> UUID {
            let rawId = (dict["id"] as? String) ?? UUID().uuidString
            let id = UUID(uuidString: rawId) ?? UUID()
            sourceIdToUUID[rawId] = id
            sourceIdToUUID[rawId.lowercased()] = id

            let rawTitle = ((dict["title"] as? String) ?? "Topic").trimmingCharacters(in: .whitespacesAndNewlines)
            var noteText = ""
            if let notesObj = dict["notes"] as? [String: Any],
               let plainObj = notesObj["plain"] as? [String: Any],
               let content = plainObj["content"] as? String {
                noteText = content
            }
            let labels = (dict["labels"] as? [String]) ?? []
            var mappedMarker: MindMapMarker? = nil
            if let markers = dict["markers"] as? [[String: Any]],
               let firstMarkerId = markers.first?["markerId"] as? String,
               let xm = XmindWorkbookInterop.marker(fromXmindId: firstMarkerId) {
                mappedMarker = MindMapMarker(rawValue: xm.rawValue)
            }
            let isFolded = ((dict["branch"] as? String)?.lowercased() == "folded")
            var floatingPos: MindMapPoint? = nil
            if isDetached {
                if let posObj = dict["position"] as? [String: Any],
                   let px = posObj["x"] as? Double,
                   let py = posObj["y"] as? Double {
                    floatingPos = MindMapPoint(x: px, y: py)
                } else {
                    floatingPos = MindMapPoint(x: 360, y: -180)
                }
            }

            var calloutText: String? = nil
            if let childrenObj = dict["children"] as? [String: Any],
               let callouts = childrenObj["callout"] as? [[String: Any]],
               let firstCallout = callouts.first?["title"] as? String {
                calloutText = firstCallout
            }

            let hyperlink = dict["href"] as? String
            let primaryLink = hyperlink.flatMap(AexusEntityURI.parse)
            let extensionLink = (dict["extensions"] as? [[String: Any]])?
                .first(where: { $0["provider"] as? String == xmindStudySourceProvider })?["content"] as? String
            let studySource = extensionLink.flatMap(AexusEntityURI.parse) ?? primaryLink
            let studyDocumentId = studySource?.kind == .studyDocument ? studySource?.entityId : nil
            let studyExcerptId = studySource?.kind == .studyExcerpt ? studySource?.entityId
                : studyDocumentId.flatMap { _ in studySource?.subId.flatMap(UUID.init(uuidString:)) }

            nodes.append(MindMapNodeModel(
                id: id,
                parentId: isDetached ? nil : parentId,
                title: rawTitle.isEmpty ? "Topic" : rawTitle,
                noteText: noteText,
                sourcePageIndex: studyExcerptId == nil ? nil : studySource?.pageIndex,
                marker: mappedMarker,
                labels: labels,
                hyperlinkURL: primaryLink == nil ? hyperlink : nil,
                calloutText: calloutText,
                isCollapsed: isFolded,
                sortOrder: sortOrder,
                floatingPosition: floatingPos,
                linkedNoteId: primaryLink?.kind == .note ? primaryLink?.entityId : nil,
                linkedStudyDocumentId: studyDocumentId,
                linkedStudyExcerptId: studyExcerptId,
                createdAt: now,
                updatedAt: now
            ))

            if let bArr = dict["boundaries"] as? [[String: Any]], let firstB = bArr.first {
                let bTitle = (firstB["title"] as? String) ?? "Boundary"
                boundaries.append(MindMapBoundary(rootNodeId: id, title: bTitle))
            }

            if let childrenObj = dict["children"] as? [String: Any] {
                if let sArr = childrenObj["summary"] as? [[String: Any]], let firstS = sArr.first {
                    let sTitle = (firstS["title"] as? String) ?? "Summary"
                    summaries.append(MindMapSummary(parentNodeId: id, title: sTitle))
                }
                if let attached = childrenObj["attached"] as? [[String: Any]] {
                    for (idx, childDict) in attached.enumerated() {
                        _ = parseTopicDict(childDict, parentId: id, sortOrder: idx, isDetached: false)
                    }
                }
                if let detached = childrenObj["detached"] as? [[String: Any]] {
                    for (idx, detDict) in detached.enumerated() {
                        _ = parseTopicDict(detDict, parentId: nil, sortOrder: idx, isDetached: true)
                    }
                }
            }
            return id
        }

        let rootUUID = parseTopicDict(rootDict, parentId: nil, sortOrder: 0, isDetached: false)
        var relationships: [MindMapRelationship] = []
        if let rels = firstSheet["relationships"] as? [[String: Any]] {
            for r in rels {
                if let sRaw = r["end1Id"] as? String,
                   let tRaw = r["end2Id"] as? String,
                   let src = sourceIdToUUID[sRaw] ?? sourceIdToUUID[sRaw.lowercased()],
                   let dst = sourceIdToUUID[tRaw] ?? sourceIdToUUID[tRaw.lowercased()] {
                    let label = (r["title"] as? String) ?? "Related"
                    relationships.append(MindMapRelationship(sourceNodeId: src, targetNodeId: dst, label: label))
                }
            }
        }

        let sheetTitle = ((firstSheet["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rootTitle = nodes.first(where: { $0.id == rootUUID })?.title ?? ""
        let resolvedTitle = !sheetTitle.isEmpty ? sheetTitle : (!rootTitle.isEmpty ? rootTitle : fallbackTitle)

        return MindMapDocument(
            id: UUID(),
            title: resolvedTitle,
            structureRaw: detectedStructure.rawValue,
            themeId: "classicPaper",
            rootNodeId: rootUUID,
            nodes: nodes,
            annotations: MindMapAnnotationsPayload(
                boundaries: boundaries,
                summaries: summaries,
                relationships: relationships
            ),
            linkedStudyDocId: nodes.first(where: { $0.id == rootUUID })?.linkedStudyDocumentId,
            createdAt: now,
            updatedAt: now
        )
    }

    private static func extractXmindContentJSON(from data: Data) -> Data? {
        if let _ = try? JSONSerialization.jsonObject(with: data) {
            return data
        }
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("aexus-mm-inspect-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let zipURL = tempDir.appendingPathComponent("in.xmind")
            try data.write(to: zipURL)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            proc.arguments = ["-q", "-o", zipURL.path, "content.json", "-d", tempDir.path]
            try proc.run()
            proc.waitUntilExit()
            return try? Data(contentsOf: tempDir.appendingPathComponent("content.json"))
        } catch {
            return nil
        }
    }

    private static func convertImportedWorkbook(
        _ workbook: XmindImportedWorkbook,
        structure: MindMapStructure,
        fallbackTitle: String
    ) -> MindMapDocument {
        let now = Date()
        var nodes: [MindMapNodeModel] = []
        var sourceIdToUUID: [String: UUID] = [:]
        var boundaries: [MindMapBoundary] = []
        var summaries: [MindMapSummary] = []

        func walk(_ topic: XmindImportedTopic, parentId: UUID?, sortOrder: Int) -> UUID {
            let id = UUID()
            sourceIdToUUID[topic.sourceId] = id
            let mappedMarker = topic.marker.flatMap { MindMapMarker(rawValue: $0.rawValue) }
            let model = MindMapNodeModel(
                id: id,
                parentId: parentId,
                title: topic.title.isEmpty ? "Topic" : topic.title,
                noteText: topic.noteText,
                marker: mappedMarker,
                labels: topic.labels,
                calloutText: topic.calloutText,
                sortOrder: sortOrder,
                createdAt: now,
                updatedAt: now
            )
            nodes.append(model)
            if let bTitle = topic.boundaryTitle, !bTitle.isEmpty {
                boundaries.append(MindMapBoundary(rootNodeId: id, title: bTitle))
            }
            if let sTitle = topic.summaryTitle, !sTitle.isEmpty {
                summaries.append(MindMapSummary(parentNodeId: id, title: sTitle))
            }
            for (idx, child) in topic.children.enumerated() {
                _ = walk(child, parentId: id, sortOrder: idx)
            }
            return id
        }

        let rootUUID = walk(workbook.rootTopic, parentId: nil, sortOrder: 0)
        var relationships: [MindMapRelationship] = []
        for rel in workbook.relationships {
            if let src = sourceIdToUUID[rel.sourceTopicId], let dst = sourceIdToUUID[rel.targetTopicId] {
                relationships.append(MindMapRelationship(sourceNodeId: src, targetNodeId: dst, label: rel.title))
            }
        }

        let resolvedTitle = workbook.rootTopic.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (workbook.sheetTitle.isEmpty ? fallbackTitle : workbook.sheetTitle)
            : workbook.rootTopic.title

        return MindMapDocument(
            id: UUID(),
            title: resolvedTitle,
            structureRaw: structure.rawValue,
            themeId: "classicPaper",
            rootNodeId: rootUUID,
            nodes: nodes,
            annotations: MindMapAnnotationsPayload(
                boundaries: boundaries,
                summaries: summaries,
                relationships: relationships
            ),
            createdAt: now,
            updatedAt: now
        )
    }

    private static func xmindStructureClass(for structure: MindMapStructure) -> String {
        switch structure {
        case .mindMap: return "org.xmind.ui.map.unbalanced"
        case .logicChart: return "org.xmind.ui.logic.right"
        case .braceMap: return "org.xmind.ui.brace.right"
        case .orgChart: return "org.xmind.ui.org-chart.down"
        case .treeChart: return "org.xmind.ui.tree.right"
        case .timeline: return "org.xmind.ui.timeline.horizontal"
        case .fishbone: return "org.xmind.ui.fishbone.leftHeaded"
        }
    }

    // MARK: - 2. OPML 2.0 XML Import & Export

    public static func exportOPML(document: MindMapDocument) -> String {
        func escapeXML(_ raw: String) -> String {
            raw
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&apos;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "&#10;")
        }

        func renderNode(_ node: MindMapNodeModel, indent: String) -> String {
            var attrs = "text=\"\(escapeXML(node.displayTitle))\""
            if !node.noteText.isEmpty {
                attrs += " _note=\"\(escapeXML(node.noteText))\""
            }
            if !node.labels.isEmpty {
                attrs += " category=\"\(escapeXML(node.labels.joined(separator: ",")))\""
            }
            if let marker = node.marker {
                attrs += " _marker=\"\(escapeXML(marker.rawValue))\""
            }
            if let noteId = node.linkedNoteId {
                attrs += " _aexusNoteId=\"\(noteId.uuidString)\""
            }
            let kids = document.children(of: node.id)
            if kids.isEmpty {
                return "\(indent)<outline \(attrs)/>"
            }
            var lines = ["\(indent)<outline \(attrs)>"]
            for k in kids {
                lines.append(renderNode(k, indent: indent + "  "))
            }
            lines.append("\(indent)</outline>")
            return lines.joined(separator: "\n")
        }

        var bodyLines: [String] = []
        if let root = document.rootNode {
            bodyLines.append(renderNode(root, indent: "    "))
        }
        for fl in document.floatingTopics {
            bodyLines.append(renderNode(fl, indent: "    "))
        }

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>\(escapeXML(document.title))</title>
            <generator>Aexus-Note MindMap Studio</generator>
          </head>
          <body>
        \(bodyLines.joined(separator: "\n"))
          </body>
        </opml>
        """
    }

    public static func importOPML(_ xmlString: String, fallbackTitle: String = "Imported OPML") -> MindMapDocument? {
        guard let data = xmlString.data(using: .utf8) else { return nil }
        final class OPMLDelegate: NSObject, XMLParserDelegate {
            var headTitle: String = ""
            var insideTitle = false
            var nodes: [MindMapNodeModel] = []
            var parentStack: [UUID] = []
            var sortCounters: [UUID?: Int] = [:]

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    insideTitle = true
                    return
                }
                guard lower == "outline" else { return }
                let text = (attributeDict["text"] ?? attributeDict["title"] ?? "Topic").trimmingCharacters(in: .whitespacesAndNewlines)
                let note = attributeDict["_note"] ?? attributeDict["note"] ?? ""
                let cats = (attributeDict["category"] ?? "")
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let marker = attributeDict["_marker"].flatMap { MindMapMarker(rawValue: $0) }
                let parentId = parentStack.last
                let ord = sortCounters[parentId, default: 0]
                sortCounters[parentId] = ord + 1

                let node = MindMapNodeModel(
                    id: UUID(),
                    parentId: parentId,
                    title: text.isEmpty ? "Topic" : text,
                    noteText: note,
                    marker: marker,
                    labels: cats,
                    sortOrder: ord,
                    linkedNoteId: attributeDict["_aexusNoteId"].flatMap(UUID.init(uuidString:))
                )
                nodes.append(node)
                parentStack.append(node.id)
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if insideTitle { headTitle += string }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    insideTitle = false
                } else if lower == "outline", !parentStack.isEmpty {
                    parentStack.removeLast()
                }
            }
        }

        let delegate = OPMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.nodes.isEmpty else { return nil }

        let topLevelRoots = delegate.nodes.filter { $0.parentId == nil }
        let cleanHead = delegate.headTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var finalNodes = delegate.nodes
        let rootId: UUID
        let finalTitle: String

        if topLevelRoots.count == 1 {
            rootId = topLevelRoots[0].id
            finalTitle = cleanHead.isEmpty ? topLevelRoots[0].displayTitle : cleanHead
        } else {
            let wrapperId = UUID()
            finalTitle = cleanHead.isEmpty ? fallbackTitle : cleanHead
            for i in finalNodes.indices where finalNodes[i].parentId == nil {
                finalNodes[i].parentId = wrapperId
            }
            finalNodes.insert(MindMapNodeModel(id: wrapperId, parentId: nil, title: finalTitle, sortOrder: 0), at: 0)
            rootId = wrapperId
        }

        return MindMapDocument(
            title: finalTitle,
            rootNodeId: rootId,
            nodes: finalNodes
        )
    }

    // MARK: - 3. Markdown Outline Import / Export & `Note` Bidirectional Compilation

    public static func compileToNoteDocument(_ document: MindMapDocument) -> NoteDocument {
        ImportExportService().parseMarkdown(exportMarkdownOutline(document: document))
    }

    public static func exportMarkdownOutline(document: MindMapDocument) -> String {
        var lines: [String] = []
        guard let root = document.rootNode else { return "# \(document.title)\n" }

        lines.append("# \(root.displayTitle)")
        if !root.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("")
            lines.append("> \(root.noteText.replacingOccurrences(of: "\n", with: "\n> "))")
        }
        lines.append("")

        func writeBranch(_ node: MindMapNodeModel, depth: Int) {
            let markerPrefix: String = {
                if node.marker == .task100 { return "[x] " }
                if let m = node.marker, m.impliedProgress != nil { return "[ ] " }
                return ""
            }()
            let labelSuffix = node.labels.isEmpty ? "" : " " + node.labels.map { "#\($0)" }.joined(separator: " ")
            if depth <= 2 {
                let hashes = String(repeating: "#", count: depth + 1)
                lines.append("\(hashes) \(markerPrefix)\(node.displayTitle)\(labelSuffix)")
            } else {
                let indent = String(repeating: "  ", count: depth - 3)
                lines.append("\(indent)- \(markerPrefix)\(node.displayTitle)\(labelSuffix)")
            }
            let trimmedNote = node.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedNote.isEmpty {
                let indent = depth <= 2 ? "" : String(repeating: "  ", count: max(0, depth - 2))
                lines.append("\(indent)> \(trimmedNote.replacingOccurrences(of: "\n", with: "\n\(indent)> "))")
            }
            for child in document.children(of: node.id) {
                writeBranch(child, depth: depth + 1)
            }
        }

        for mainBranch in document.children(of: root.id) {
            writeBranch(mainBranch, depth: 1)
            lines.append("")
        }

        if !document.floatingTopics.isEmpty {
            lines.append("## Floating Topics")
            for fl in document.floatingTopics {
                writeBranch(fl, depth: 3)
            }
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    public static func importMarkdownOutline(
        _ markdown: String,
        fallbackTitle: String = "Imported Outline",
        linkedNoteId: UUID? = nil
    ) -> MindMapDocument {
        let rawLines = markdown.components(separatedBy: .newlines)
        let now = Date()
        let rootId = UUID()
        var resolvedTitle = fallbackTitle
        var hasConsumedH1 = false

        var nodes: [MindMapNodeModel] = [
            MindMapNodeModel(id: rootId, parentId: nil, title: fallbackTitle, linkedNoteId: linkedNoteId, createdAt: now, updatedAt: now)
        ]

        var stack: [(level: Int, id: UUID)] = [(0, rootId)]
        var sortCounters: [UUID: Int] = [:]
        var lastCreatedNodeId: UUID = rootId

        for raw in rawLines {
            let trimmedRight = raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let stripped = trimmedRight.trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty || stripped.hasPrefix("```") || stripped == "---" { continue }

            if stripped.hasPrefix(">") {
                let quoteLine = String(stripped.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !quoteLine.isEmpty, let idx = nodes.firstIndex(where: { $0.id == lastCreatedNodeId }) {
                    nodes[idx].noteText = nodes[idx].noteText.isEmpty ? quoteLine : "\(nodes[idx].noteText)\n\(quoteLine)"
                }
                continue
            }

            var hashCount = 0
            for ch in stripped {
                if ch == "#" { hashCount += 1 } else { break }
            }
            if hashCount >= 1 && hashCount <= 6 && stripped.dropFirst(hashCount).first == " " {
                let headingBody = String(stripped.dropFirst(hashCount)).trimmingCharacters(in: .whitespaces)
                guard !headingBody.isEmpty else { continue }
                if hashCount == 1 && !hasConsumedH1 && nodes.count == 1 {
                    hasConsumedH1 = true
                    resolvedTitle = headingBody
                    nodes[0].title = headingBody
                    lastCreatedNodeId = rootId
                    continue
                }
                let effectiveLevel = hasConsumedH1 ? max(1, hashCount - 1) : hashCount
                let parsed = parseTopicDecorations(headingBody)
                while stack.count > 1, let lastItem = stack.last, lastItem.level >= effectiveLevel {
                    stack.removeLast()
                }
                let parentId = stack.last?.id ?? rootId
                let ord = sortCounters[parentId, default: 0]
                sortCounters[parentId] = ord + 1
                let node = MindMapNodeModel(
                    id: UUID(),
                    parentId: parentId,
                    title: parsed.cleanTitle,
                    marker: parsed.marker,
                    labels: parsed.labels,
                    sortOrder: ord,
                    createdAt: now,
                    updatedAt: now
                )
                nodes.append(node)
                stack.append((effectiveLevel, node.id))
                lastCreatedNodeId = node.id
                continue
            }

            let leadingSpaces = raw.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            var itemBody: String? = nil
            for prefix in ["- ", "* ", "+ ", "• "] {
                if stripped.hasPrefix(prefix) {
                    itemBody = String(stripped.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            if itemBody == nil, let dotRange = stripped.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
                itemBody = String(stripped[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            }

            if let body = itemBody, !body.isEmpty {
                let baseHeadingLevel = stack.last(where: { $0.level < 10 })?.level ?? 0
                let listLevel = 10 + baseHeadingLevel * 10 + (leadingSpaces / 2)
                while stack.count > 1, let lastItem = stack.last, lastItem.level >= listLevel {
                    stack.removeLast()
                }
                let parentId = stack.last?.id ?? rootId
                let ord = sortCounters[parentId, default: 0]
                sortCounters[parentId] = ord + 1
                let parsed = parseTopicDecorations(body)
                let node = MindMapNodeModel(
                    id: UUID(),
                    parentId: parentId,
                    title: parsed.cleanTitle,
                    marker: parsed.marker,
                    labels: parsed.labels,
                    sortOrder: ord,
                    createdAt: now,
                    updatedAt: now
                )
                nodes.append(node)
                stack.append((listLevel, node.id))
                lastCreatedNodeId = node.id
            } else if nodes.count == 1 && !hasConsumedH1 {
                let ord = sortCounters[rootId, default: 0]
                sortCounters[rootId] = ord + 1
                let parsed = parseTopicDecorations(stripped)
                let node = MindMapNodeModel(
                    id: UUID(),
                    parentId: rootId,
                    title: parsed.cleanTitle,
                    marker: parsed.marker,
                    labels: parsed.labels,
                    sortOrder: ord,
                    createdAt: now,
                    updatedAt: now
                )
                nodes.append(node)
                lastCreatedNodeId = node.id
            }
        }

        return MindMapDocument(
            title: resolvedTitle,
            folderId: nil,
            structureRaw: MindMapStructure.mindMap.rawValue,
            themeId: "classicPaper",
            rootNodeId: rootId,
            nodes: nodes,
            linkedNoteId: linkedNoteId,
            createdAt: now,
            updatedAt: now
        )
    }

    /// Compiles an Aexus `Note` (via its rich `NoteDocument` AST or `plainText`) into a standalone `MindMapDocument`.
    public static func compileFromNote(_ note: Note) -> MindMapDocument {
        let trimmedTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rootTitle = trimmedTitle.isEmpty ? "Untitled Note" : trimmedTitle
        if !note.document.segments.isEmpty {
            var mdLines: [String] = ["# \(rootTitle)"]
            for segment in note.document.segments {
                switch segment {
                case .richText(_, let paragraphs):
                    for p in paragraphs {
                        let txt = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !txt.isEmpty else { continue }
                        if txt == rootTitle && mdLines.count == 1 { continue }
                        switch p.style {
                        case .title, .heading:
                            mdLines.append("## \(txt)")
                        case .subheading:
                            mdLines.append("### \(txt)")
                        case .bulletList, .dashedList, .numberedList:
                            let indent = String(repeating: "  ", count: max(0, p.indentLevel))
                            mdLines.append("\(indent)- \(txt)")
                        case .checklist:
                            let indent = String(repeating: "  ", count: max(0, p.indentLevel))
                            let check = p.isChecked ? "[x]" : "[ ]"
                            mdLines.append("\(indent)- \(check) \(txt)")
                        case .blockQuote:
                            mdLines.append("> \(txt)")
                        case .body, .monostyled:
                            mdLines.append("- \(txt)")
                        }
                    }
                case .latex(_, let expr):
                    let clean = expr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { mdLines.append("- $\(clean)$") }
                default:
                    break
                }
            }
            if mdLines.count > 1 {
                var compiled = importMarkdownOutline(mdLines.joined(separator: "\n"), fallbackTitle: rootTitle, linkedNoteId: note.id)
                compiled.folderId = note.folderId
                return compiled
            }
        }
        var compiled = importMarkdownOutline(note.plainText, fallbackTitle: rootTitle, linkedNoteId: note.id)
        compiled.folderId = note.folderId
        return compiled
    }

    private static func parseTopicDecorations(_ raw: String) -> (cleanTitle: String, marker: MindMapMarker?, labels: [String]) {
        var text = raw.trimmingCharacters(in: .whitespaces)
        var marker: MindMapMarker? = nil
        if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
            marker = .task100
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        } else if text.hasPrefix("[ ] ") {
            marker = .task0
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }

        var labels: [String] = []
        let tokens = text.split(separator: " ")
        var keptTokens: [Substring] = []
        for tok in tokens {
            if tok.hasPrefix("#") && tok.count > 1 {
                labels.append(String(tok.dropFirst()))
            } else {
                keptTokens.append(tok)
            }
        }
        let cleaned = keptTokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return (cleaned.isEmpty ? raw : cleaned, marker, labels)
    }

    // MARK: - 4. Visual Canvas Bidirectional Compilers (`MindMap <-> Draw.io`)

    /// Compiles a standalone `MindMapDocument` directly into an uncompressed Draw.io `<mxfile>` architecture diagram,
    /// preserving layout geometry, branch colors, boundary containers, cross-branch relationships, and `linkedNoteId` bindings.
    public static func compileMindMapToDrawioXML(
        document: MindMapDocument,
        structureOverride: MindMapStructure? = nil
    ) -> (xml: String, bindings: [(cellId: String, label: String, noteId: UUID)], nodeCount: Int, edgeCount: Int) {
        let snapshot = MindMapTreeLayoutEngine.layout(
            document: document,
            structureOverride: structureOverride,
            canvasSize: CGSize(width: 1440, height: 920)
        )
        let bounds = snapshot.worldBounds
        let shiftX = 88.0 - Double(bounds.minX)
        let shiftY = 88.0 - Double(bounds.minY)

        var nodeSpecs: [DrawioGeneratedNodeSpec] = []
        var edgeSpecs: [DrawioGeneratedEdgeSpec] = []
        var bindings: [(cellId: String, label: String, noteId: UUID)] = []

        // 1. Render MindMap Boundaries first as soft dashed background group frames
        for (bIdx, boundary) in snapshot.boundaries.enumerated() {
            let bHex = boundary.colorHex.hasPrefix("#") ? boundary.colorHex : "#3B82F6"
            let fillHex = softPastelFillHex(forAccentHex: bHex)
            let titleHTML = boundary.title.isEmpty
                ? ""
                : "<b>\(DrawioLabelSanitizer.escapeHTMLText(boundary.title))</b>"
            let style = "rounded=1;arcSize=12;whiteSpace=wrap;html=1;dashed=1;dashPattern=6 4;fillColor=\(fillHex);fillOpacity=45;strokeColor=\(bHex);fontColor=\(bHex);verticalAlign=top;align=left;spacingLeft=12;spacingTop=8;fontSize=12;fontFamily=PingFang SC;strokeWidth=1.5;"
            nodeSpecs.append(
                DrawioGeneratedNodeSpec(
                    cellId: "mm_boundary_\(bIdx)",
                    label: titleHTML,
                    noteId: nil,
                    x: Double(boundary.rect.minX) + shiftX,
                    y: Double(boundary.rect.minY) + shiftY,
                    width: max(120, Double(boundary.rect.width)),
                    height: max(72, Double(boundary.rect.height)),
                    style: style
                )
            )
        }

        // 2. Render visible MindMap Topic Nodes with curated Light Paper / Morandi semantic styling
        var cellIdByNodeId: [UUID: String] = [:]
        var renderedTopicCount = 0
        for (idx, node) in document.nodes.enumerated() where !snapshot.hiddenNodeIds.contains(node.id) {
            guard let frame = snapshot.nodeFrames[node.id] else { continue }
            renderedTopicCount += 1
            let isRoot = (node.id == document.rootNodeId)
            let depth = snapshot.nodeDepths[node.id] ?? (isRoot ? 0 : 1)
            let cid = "mm_node_\(idx)_\(node.id.uuidString.prefix(6))"
            cellIdByNodeId[node.id] = cid

            let branchHex = snapshot.branchColorByNodeId[node.id] ?? "#2563EB"
            let numPrefix = snapshot.numberingByNodeId[node.id]
            let titleWithNumber = (numPrefix != nil && !(numPrefix?.isEmpty ?? true))
                ? "\(numPrefix ?? "") \(node.displayTitle)"
                : node.displayTitle

            var metaTokens: [String] = []
            if let marker = node.marker {
                metaTokens.append(marker.shortBadgeText)
            }
            if !node.labels.isEmpty {
                metaTokens.append(node.labels.prefix(3).map { "#\($0)" }.joined(separator: " "))
            }
            let cleanNote = node.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanNote.isEmpty {
                metaTokens.append(String(cleanNote.prefix(42)))
            }

            let htmlLabel: String
            if let eq = node.equationLatex?.trimmingCharacters(in: .whitespacesAndNewlines), !eq.isEmpty {
                htmlLabel = "<b>\(DrawioLabelSanitizer.escapeHTMLText(titleWithNumber))</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;\">$$\(DrawioLabelSanitizer.escapeHTMLText(eq))$$</div>"
            } else if !metaTokens.isEmpty {
                let subColor = isRoot ? "#CBD5E1" : "#64748B"
                let subLine = DrawioLabelSanitizer.escapeHTMLText(metaTokens.joined(separator: " · "))
                htmlLabel = "<b>\(DrawioLabelSanitizer.escapeHTMLText(titleWithNumber))</b><div data-aexus-spec=\"1\" style=\"margin-top:3px;font-size:11px;color:\(subColor);\">\(subLine)</div>"
            } else {
                htmlLabel = isRoot || depth == 1
                    ? "<b>\(DrawioLabelSanitizer.escapeHTMLText(titleWithNumber))</b>"
                    : DrawioLabelSanitizer.escapeHTMLText(titleWithNumber)
            }

            let style: String
            if isRoot {
                style = "rounded=1;arcSize=18;whiteSpace=wrap;html=1;fillColor=#1E293B;strokeColor=#0F172A;fontColor=#FFFFFF;fontStyle=1;fontSize=15;fontFamily=PingFang SC;strokeWidth=2;spacing=10;"
            } else if node.resolvedShape == .capsule {
                let fillHex = softPastelFillHex(forAccentHex: branchHex)
                style = "rounded=1;arcSize=50;whiteSpace=wrap;html=1;fillColor=\(fillHex);strokeColor=\(branchHex);fontColor=#0F172A;fontSize=13;fontFamily=PingFang SC;strokeWidth=1.75;spacing=8;"
            } else if node.resolvedShape == .diamond {
                let fillHex = softPastelFillHex(forAccentHex: branchHex)
                style = "rhombus;whiteSpace=wrap;html=1;fillColor=\(fillHex);strokeColor=\(branchHex);fontColor=#0F172A;fontSize=12.5;fontFamily=PingFang SC;strokeWidth=1.75;"
            } else {
                let fillHex = depth == 1 ? softPastelFillHex(forAccentHex: branchHex) : "#FFFFFF"
                style = "rounded=1;arcSize=14;whiteSpace=wrap;html=1;fillColor=\(fillHex);strokeColor=\(branchHex);fontColor=#0F172A;fontSize=\(depth == 1 ? 13.5 : 12.5);fontFamily=PingFang SC;strokeWidth=\(depth == 1 ? 1.85 : 1.4);spacing=8;"
            }

            nodeSpecs.append(
                DrawioGeneratedNodeSpec(
                    cellId: cid,
                    label: htmlLabel,
                    noteId: node.linkedNoteId,
                    x: Double(frame.minX) + shiftX,
                    y: Double(frame.minY) + shiftY,
                    width: max(136, Double(frame.width) + 12),
                    height: max(46, Double(frame.height) + 6),
                    style: style
                )
            )

            if let noteId = node.linkedNoteId {
                bindings.append((cellId: cid, label: node.displayTitle, noteId: noteId))
            }
        }

        // 3. Route hierarchical tree edges
        for (eIdx, edge) in snapshot.edges.enumerated() {
            guard let srcCell = cellIdByNodeId[edge.sourceId],
                  let dstCell = cellIdByNodeId[edge.targetId] else { continue }
            let stroke = edge.colorHex.hasPrefix("#") ? edge.colorHex : "#475569"
            let curvedFlag = (edge.kind == .roundedElbow) ? "0" : "1"
            let style = "edgeStyle=orthogonalEdgeStyle;curved=\(curvedFlag);rounded=1;orthogonalLoop=1;jettySize=auto;html=1;strokeColor=\(stroke);strokeWidth=2;endArrow=block;endFill=1;fontFamily=PingFang SC;"
            edgeSpecs.append(
                DrawioGeneratedEdgeSpec(
                    cellId: "mm_edge_\(eIdx)",
                    sourceCellId: srcCell,
                    targetCellId: dstCell,
                    label: "",
                    style: style
                )
            )
        }

        // 4. Route cross-branch MindMap Relationships as dashed semantic curved connectors
        for (rIdx, rel) in document.annotations.relationships.enumerated() {
            guard let srcCell = cellIdByNodeId[rel.sourceNodeId],
                  let dstCell = cellIdByNodeId[rel.targetNodeId] else { continue }
            let stroke = rel.colorHex.hasPrefix("#") ? rel.colorHex : "#F97316"
            let style = "edgeStyle=orthogonalEdgeStyle;curved=1;rounded=1;dashed=1;dashPattern=6 4;html=1;strokeColor=\(stroke);fontColor=\(stroke);strokeWidth=2;endArrow=open;endFill=0;fontSize=11;fontFamily=PingFang SC;"
            edgeSpecs.append(
                DrawioGeneratedEdgeSpec(
                    cellId: "mm_rel_\(rIdx)",
                    sourceCellId: srcCell,
                    targetCellId: dstCell,
                    label: rel.label,
                    style: style
                )
            )
        }

        let pageTitle = document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Visual Diagram"
            : document.title
        let xml = DrawioCompilerEngine.buildMxFileXML(
            pageName: pageTitle,
            nodes: nodeSpecs,
            edges: edgeSpecs
        )
        return (xml, bindings, renderedTopicCount, edgeSpecs.count)
    }

    /// Extracts a Draw.io `<mxfile>` diagram into a rich standalone `MindMapDocument`
    /// while preserving topological hierarchy, DAG cross-relationships, colors, equations, and `Note` bindings.
    public static func compileDrawioDiagramToMindMap(
        diagram: DrawioDiagram,
        bindings: [DrawioNodeBinding] = []
    ) -> MindMapDocument {
        struct CellKey: Hashable {
            let page: String
            let cell: String
        }

        struct RawVertex {
            let cellId: CellKey
            let rawLabel: String
            let plainTitle: String
            let subtitleNote: String
            let equation: String?
            let strokeHex: String?
            let shape: MindMapNodeShape?
            let isContainerGroup: Bool
            let x: Double
            let y: Double
            let noteId: UUID?
        }

        struct RawEdge {
            let sourceId: CellKey
            let targetId: CellKey
            let label: String
        }

        final class MxDiagramExtractor: NSObject, XMLParserDelegate {
            var vertices: [RawVertex] = []
            var edges: [RawEdge] = []
            var pageId = "page-1"
            var pageIds = Set<String>()
            var pendingObjectId: String?
            var pendingLabel: String?
            var pendingNoteId: UUID?
            var activeCell: (id: String, label: String, style: String, noteId: UUID?)?

            private func styleToken(_ key: String, in style: String) -> String? {
                for item in style.split(separator: ";") {
                    let kv = item.split(separator: "=", maxSplits: 1)
                    if kv.count == 2 && kv[0] == key {
                        let val = String(kv[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !val.isEmpty && val != "none" { return val }
                    }
                }
                return nil
            }

            func parser(
                _ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attr: [String: String] = [:]
            ) {
                switch elementName {
                case "diagram":
                    let number = pageIds.count + 1
                    var id = attr["id"].flatMap { $0.isEmpty ? nil : $0 } ?? "page-\(number)"
                    while !pageIds.insert(id).inserted { id += "_\(number)" }
                    pageId = id
                case "UserObject", "object":
                    pendingObjectId = attr["id"]
                    pendingLabel = attr["label"]
                    pendingNoteId = attr["aexusNoteId"].flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                case "mxCell":
                    let cid = attr["id"] ?? pendingObjectId ?? ""
                    guard !cid.isEmpty, cid != "0", cid != "1" else { return }
                    let style = attr["style"] ?? ""
                    let rawLbl = pendingLabel ?? attr["value"] ?? ""
                    if attr["vertex"] == "1" {
                        let nid = pendingNoteId ?? attr["aexusNoteId"].flatMap { UUID(uuidString: $0) }
                        activeCell = (cid, rawLbl, style, nid)
                    } else if attr["edge"] == "1",
                              let src = attr["source"],
                              let dst = attr["target"],
                              !src.isEmpty, !dst.isEmpty, src != dst {
                        edges.append(RawEdge(
                            sourceId: CellKey(page: pageId, cell: src),
                            targetId: CellKey(page: pageId, cell: dst),
                            label: DrawioLabelSanitizer.plainTitle(from: rawLbl)
                        ))
                    }
                case "mxGeometry":
                    guard let cell = activeCell, attr["relative"] != "1" else { return }
                    let x = Double(attr["x"] ?? "0") ?? 0
                    let y = Double(attr["y"] ?? "0") ?? 0
                    let w = Double(attr["width"] ?? "160") ?? 160
                    let h = Double(attr["height"] ?? "60") ?? 60
                    guard w > 12 && h > 12 else { return }

                    let primary = DrawioLabelSanitizer.primaryNoteTitle(from: cell.label)
                    let fullPlain = DrawioLabelSanitizer.plainTitle(from: cell.label)
                    var subtitle = ""
                    if fullPlain.count > primary.count, fullPlain.hasPrefix(primary) {
                        subtitle = String(fullPlain.dropFirst(primary.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    var latexExpr: String? = nil
                    if let eqRange = cell.label.range(of: #"\$\$(.+?)\$\$"#, options: .regularExpression) {
                        let rawEq = String(cell.label[eqRange]).replacingOccurrences(of: "$$", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rawEq.isEmpty {
                            latexExpr = DrawioLabelSanitizer.decodeHTMLEntities(rawEq)
                        }
                    }

                    let stroke = styleToken("strokeColor", in: cell.style)
                    let isDashedGroup = (cell.id.hasPrefix("mm_boundary_"))
                        || (cell.style.contains("dashed=1") && w >= 280 && h >= 180)
                    let mappedShape: MindMapNodeShape? = {
                        if cell.style.contains("rhombus") { return .diamond }
                        if cell.style.contains("arcSize=50") || cell.style.contains("ellipse") { return .capsule }
                        return nil
                    }()

                    vertices.append(RawVertex(
                        cellId: CellKey(page: pageId, cell: cell.id),
                        rawLabel: cell.label,
                        plainTitle: primary.isEmpty ? (fullPlain.isEmpty ? L10n.t("模块节点", "Module Node") : fullPlain) : primary,
                        subtitleNote: subtitle,
                        equation: latexExpr,
                        strokeHex: (stroke?.hasPrefix("#") == true && stroke != "#0F172A") ? stroke : nil,
                        shape: mappedShape,
                        isContainerGroup: isDashedGroup,
                        x: x,
                        y: y,
                        noteId: cell.noteId
                    ))
                default:
                    break
                }
            }

            func parser(
                _ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?
            ) {
                if elementName == "mxCell" {
                    activeCell = nil
                } else if elementName == "UserObject" || elementName == "object" {
                    pendingObjectId = nil
                    pendingLabel = nil
                    pendingNoteId = nil
                }
            }
        }

        let bindingByCellId = Dictionary(
            bindings.map { (CellKey(page: $0.pageId, cell: $0.cellId), $0.noteId) },
            uniquingKeysWith: { first, _ in first }
        )
        let baseTitle = diagram.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("节点流图提取导图", "Extracted Mind Map")
            : diagram.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()

        let delegate = MxDiagramExtractor()
        if let xmlData = diagram.xmlContent.data(using: .utf8), !xmlData.isEmpty {
            let parser = XMLParser(data: xmlData)
            parser.delegate = delegate
            _ = parser.parse()
        }

        // Ignore repeated geometry/IDs within a malformed page. A different page can reuse any cell ID.
        var seen = Set<CellKey>()
        let topicVertices = delegate.vertices.filter { !$0.isContainerGroup && seen.insert($0.cellId).inserted }
        guard !topicVertices.isEmpty else {
            let rootId = UUID()
            return MindMapDocument(
                title: baseTitle,
                icon: "arrow.triangle.branch",
                folderId: diagram.folderId,
                structureRaw: MindMapStructure.logicChart.rawValue,
                themeId: "classicPaper",
                rootNodeId: rootId,
                nodes: [
                    MindMapNodeModel(id: rootId, parentId: nil, title: baseTitle, createdAt: now, updatedAt: now)
                ],
                createdAt: now,
                updatedAt: now
            )
        }

        let sortedVertices = topicVertices.sorted { lhs, rhs in
            if abs(lhs.x - rhs.x) > 24 { return lhs.x < rhs.x }
            return lhs.y < rhs.y
        }
        let validCellIds = Set(sortedVertices.map(\.cellId))
        let validEdges = delegate.edges.filter {
            validCellIds.contains($0.sourceId) && validCellIds.contains($0.targetId) && $0.sourceId != $0.targetId
        }

        var inDegree: [CellKey: Int] = Dictionary(uniqueKeysWithValues: sortedVertices.map { ($0.cellId, 0) })
        var outgoing: [CellKey: [RawEdge]] = [:]
        for edge in validEdges {
            outgoing[edge.sourceId, default: []].append(edge)
            inDegree[edge.targetId, default: 0] += 1
        }

        let zeroInCandidates = sortedVertices.filter { (inDegree[$0.cellId] ?? 0) == 0 }
        let uuidByCellId: [CellKey: UUID] = Dictionary(uniqueKeysWithValues: sortedVertices.map { ($0.cellId, UUID()) })

        var nodes: [MindMapNodeModel] = []
        var relationships: [MindMapRelationship] = []
        var visitedCells = Set<CellKey>()
        var sortCounters: [UUID: Int] = [:]

        let rootUUID: UUID
        var bfsQueue: [CellKey] = []

        if zeroInCandidates.count == 1, let singleRoot = zeroInCandidates.first, let singleUUID = uuidByCellId[singleRoot.cellId] {
            rootUUID = singleUUID
            visitedCells.insert(singleRoot.cellId)
            bfsQueue.append(singleRoot.cellId)
            nodes.append(MindMapNodeModel(
                id: singleUUID,
                parentId: nil,
                title: singleRoot.plainTitle,
                noteText: singleRoot.subtitleNote,
                shapeHex: singleRoot.shape?.rawValue,
                colorHex: singleRoot.strokeHex,
                equationLatex: singleRoot.equation,
                sortOrder: 0,
                linkedNoteId: singleRoot.noteId ?? bindingByCellId[singleRoot.cellId],
                createdAt: now,
                updatedAt: now
            ))
        } else {
            rootUUID = UUID()
            nodes.append(MindMapNodeModel(
                id: rootUUID,
                parentId: nil,
                title: baseTitle,
                noteText: L10n.t("提取自节点流图「\(baseTitle)」", "Extracted from Node Flow \"\(baseTitle)\""),
                sortOrder: 0,
                createdAt: now,
                updatedAt: now
            ))
            let seeds = zeroInCandidates.isEmpty ? [sortedVertices[0]] : zeroInCandidates
            for seed in seeds {
                guard let seedUUID = uuidByCellId[seed.cellId], visitedCells.insert(seed.cellId).inserted else { continue }
                let ord = sortCounters[rootUUID, default: 0]
                sortCounters[rootUUID] = ord + 1
                nodes.append(MindMapNodeModel(
                    id: seedUUID,
                    parentId: rootUUID,
                    title: seed.plainTitle,
                    noteText: seed.subtitleNote,
                    shapeHex: seed.shape?.rawValue,
                    colorHex: seed.strokeHex,
                    equationLatex: seed.equation,
                    sortOrder: ord,
                    linkedNoteId: seed.noteId ?? bindingByCellId[seed.cellId],
                    createdAt: now,
                    updatedAt: now
                ))
                bfsQueue.append(seed.cellId)
            }
        }

        let vertexByCellId = Dictionary(uniqueKeysWithValues: sortedVertices.map { ($0.cellId, $0) })

        func drainBFS() {
            while !bfsQueue.isEmpty {
                let currentCellId = bfsQueue.removeFirst()
                guard let parentUUID = uuidByCellId[currentCellId] else { continue }
                let outEdges = (outgoing[currentCellId] ?? []).sorted { lhs, rhs in
                    let ly = vertexByCellId[lhs.targetId]?.y ?? 0
                    let ry = vertexByCellId[rhs.targetId]?.y ?? 0
                    return ly < ry
                }
                for edge in outEdges {
                    guard let targetVertex = vertexByCellId[edge.targetId],
                          let targetUUID = uuidByCellId[edge.targetId] else { continue }
                    if visitedCells.insert(edge.targetId).inserted {
                        let ord = sortCounters[parentUUID, default: 0]
                        sortCounters[parentUUID] = ord + 1
                        let combinedNote: String = {
                            if !edge.label.isEmpty && !targetVertex.subtitleNote.isEmpty {
                                return "[\(edge.label)] \(targetVertex.subtitleNote)"
                            }
                            if !edge.label.isEmpty { return L10n.t("连线语义：\(edge.label)", "Edge: \(edge.label)") }
                            return targetVertex.subtitleNote
                        }()
                        nodes.append(MindMapNodeModel(
                            id: targetUUID,
                            parentId: parentUUID,
                            title: targetVertex.plainTitle,
                            noteText: combinedNote,
                            shapeHex: targetVertex.shape?.rawValue,
                            colorHex: targetVertex.strokeHex,
                            equationLatex: targetVertex.equation,
                            sortOrder: ord,
                            linkedNoteId: targetVertex.noteId ?? bindingByCellId[targetVertex.cellId],
                            createdAt: now,
                            updatedAt: now
                        ))
                        bfsQueue.append(edge.targetId)
                    } else if parentUUID != targetUUID {
                        relationships.append(
                            MindMapRelationship(
                                sourceNodeId: parentUUID,
                                targetNodeId: targetUUID,
                                label: edge.label.isEmpty ? L10n.t("关联流向", "Flow") : edge.label,
                                colorHex: "#F97316"
                            )
                        )
                    }
                }
            }
        }

        drainBFS()

        // Attach any disconnected cycle components cleanly under root
        for leftover in sortedVertices where !visitedCells.contains(leftover.cellId) {
            guard let lUUID = uuidByCellId[leftover.cellId], visitedCells.insert(leftover.cellId).inserted else { continue }
            let ord = sortCounters[rootUUID, default: 0]
            sortCounters[rootUUID] = ord + 1
            nodes.append(MindMapNodeModel(
                id: lUUID,
                parentId: rootUUID,
                title: leftover.plainTitle,
                noteText: leftover.subtitleNote,
                shapeHex: leftover.shape?.rawValue,
                colorHex: leftover.strokeHex,
                equationLatex: leftover.equation,
                sortOrder: ord,
                linkedNoteId: leftover.noteId ?? bindingByCellId[leftover.cellId],
                createdAt: now,
                updatedAt: now
            ))
            bfsQueue.append(leftover.cellId)
            drainBFS()
        }

        var compiledDoc = MindMapDocument(
            id: UUID(),
            title: baseTitle,
            icon: MindMapStructure.logicChart.systemImage,
            folderId: diagram.folderId,
            structureRaw: MindMapStructure.logicChart.rawValue,
            themeId: "classicPaper",
            rootNodeId: rootUUID,
            nodes: nodes,
            annotations: MindMapAnnotationsPayload(relationships: relationships),
            createdAt: now,
            updatedAt: now
        )
        compiledDoc.normalizeTreeInvariants()
        return compiledDoc
    }

    private static func softPastelFillHex(forAccentHex hex: String) -> String {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt32(clean, radix: 16) else { return "#EFF6FF" }
        let r = Double((val >> 16) & 0xFF)
        let g = Double((val >> 8) & 0xFF)
        let b = Double(val & 0xFF)
        let pr = Int((255.0 * 0.89 + r * 0.11).rounded())
        let pg = Int((255.0 * 0.89 + g * 0.11).rounded())
        let pb = Int((255.0 * 0.89 + b * 0.11).rounded())
        return String(format: "#%02X%02X%02X", min(255, pr), min(255, pg), min(255, pb))
    }

    // MARK: - 5. Pure Vector SVG Export

    public static func exportSVG(document: MindMapDocument) -> String {
        let snap = MindMapTreeLayoutEngine.layout(document: document)
        let bounds = snap.worldBounds
        let w = Int(ceil(max(320, bounds.width)))
        let h = Int(ceil(max(240, bounds.height)))
        let ox = -bounds.minX
        let oy = -bounds.minY

        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        var svg: [String] = [
            #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)">"#,
            "  <rect width=\"100%\" height=\"100%\" fill=\"#FFFFFF\"/>"
        ]

        for b in snap.boundaries {
            let rx = b.rect.minX + ox
            let ry = b.rect.minY + oy
            let dash = b.isDashed ? #" stroke-dasharray="6 4""# : ""
            svg.append(#"  <rect x="\#(rx)" y="\#(ry)" width="\#(b.rect.width)" height="\#(b.rect.height)" rx="14" fill="\#(esc(b.colorHex))" fill-opacity="0.08" stroke="\#(esc(b.colorHex))" stroke-opacity="0.6"\#(dash)/>"#)
        }

        for sp in snap.spines {
            svg.append(#"  <line x1="\#(sp.start.x + ox)" y1="\#(sp.start.y + oy)" x2="\#(sp.end.x + ox)" y2="\#(sp.end.y + oy)" stroke="\#(esc(sp.colorHex))" stroke-width="3" stroke-linecap="round"/>"#)
        }

        for edge in snap.edges {
            let sx = edge.start.x + ox, sy = edge.start.y + oy
            let c1x = edge.control1.x + ox, c1y = edge.control1.y + oy
            let c2x = edge.control2.x + ox, c2y = edge.control2.y + oy
            let ex = edge.end.x + ox, ey = edge.end.y + oy
            svg.append(#"  <path d="M \#(sx) \#(sy) C \#(c1x) \#(c1y), \#(c2x) \#(c2y), \#(ex) \#(ey)" fill="none" stroke="\#(esc(edge.colorHex))" stroke-width="\#(max(1.6, edge.endWidth))" stroke-linecap="round"/>"#)
        }

        for r in snap.relationships {
            let sx = r.start.x + ox, sy = r.start.y + oy
            let c1x = r.control1.x + ox, c1y = r.control1.y + oy
            let c2x = r.control2.x + ox, c2y = r.control2.y + oy
            let ex = r.end.x + ox, ey = r.end.y + oy
            svg.append(#"  <path d="M \#(sx) \#(sy) C \#(c1x) \#(c1y), \#(c2x) \#(c2y), \#(ex) \#(ey)" fill="none" stroke="\#(esc(r.colorHex))" stroke-width="2" stroke-dasharray="6 4"/>"#)
        }

        for node in document.nodes where !snap.hiddenNodeIds.contains(node.id) {
            guard let rect = snap.nodeFrames[node.id] else { continue }
            let isRoot = (node.id == document.rootNodeId)
            let nx = rect.minX + ox, ny = rect.minY + oy
            let hex = snap.branchColorByNodeId[node.id] ?? "#E5A900"
            let fill = isRoot ? "#1E293B" : "#FFFFFF"
            let textFill = isRoot ? "#FFFFFF" : "#1E293B"
            svg.append(#"  <rect x="\#(nx)" y="\#(ny)" width="\#(rect.width)" height="\#(rect.height)" rx="10" fill="\#(fill)" stroke="\#(esc(hex))" stroke-width="1.5"/>"#)
            svg.append(#"  <text x="\#(nx + 14)" y="\#(ny + rect.height * 0.5 + 5)" font-family="-apple-system, BlinkMacSystemFont, sans-serif" font-size="\#(isRoot ? 15 : 13)" font-weight="600" fill="\#(textFill)">\#(esc(node.displayTitle))</text>"#)
        }

        svg.append("</svg>")
        return svg.joined(separator: "\n")
    }
}
