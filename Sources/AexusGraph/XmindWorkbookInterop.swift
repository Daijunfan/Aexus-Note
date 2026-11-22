import Foundation
import AexusCore

// MARK: - Xmind Pro Native Workbook Interop (.xmind Zen/2024 ZIP & .opml 2.0 XML Import / Export)

/// Hierarchical imported mind-map topic tree parsed from `.xmind` workbooks or `.opml` outlines.
public struct XmindImportedTopic: Equatable, Sendable {
    public var sourceId: String
    public var title: String
    public var noteText: String
    public var marker: XmindTopicMarker?
    public var labels: [String]
    public var calloutText: String?
    public var boundaryTitle: String?
    public var summaryTitle: String?
    public var children: [XmindImportedTopic]

    public init(
        sourceId: String = UUID().uuidString,
        title: String,
        noteText: String = "",
        marker: XmindTopicMarker? = nil,
        labels: [String] = [],
        calloutText: String? = nil,
        boundaryTitle: String? = nil,
        summaryTitle: String? = nil,
        children: [XmindImportedTopic] = []
    ) {
        self.sourceId = sourceId
        self.title = title
        self.noteText = noteText
        self.marker = marker
        self.labels = labels
        self.calloutText = calloutText
        self.boundaryTitle = boundaryTitle
        self.summaryTitle = summaryTitle
        self.children = children
    }

    public var totalNodeCount: Int {
        1 + children.reduce(0) { $0 + $1.totalNodeCount }
    }
}

/// Complete imported mind-map workbook including cross-branch relationships.
public struct XmindImportedWorkbook: Equatable, Sendable {
    public struct ImportedRelationship: Equatable, Sendable {
        public let sourceTopicId: String
        public let targetTopicId: String
        public let title: String
    }

    public var sheetTitle: String
    public var rootTopic: XmindImportedTopic
    public var relationships: [ImportedRelationship]

    public init(
        sheetTitle: String,
        rootTopic: XmindImportedTopic,
        relationships: [ImportedRelationship] = []
    ) {
        self.sheetTitle = sheetTitle
        self.rootTopic = rootTopic
        self.relationships = relationships
    }
}

/// Pure Apple-system-framework `.xmind` (Zen/2024 JSON-in-ZIP) & `.opml` 2.0 exporter and importer.
public enum XmindWorkbookInterop {

    // MARK: - 1. Authentic `.xmind` JSON Schema & ZIP Packaging

    /// Maps Aexus `DiagramFlowDirection` to official Xmind `structureClass` identifiers.
    public static func xmindStructureClass(for direction: DiagramFlowDirection) -> String {
        switch direction {
        case .mindMap: return "org.xmind.ui.map.unbalanced"
        case .leftToRight: return "org.xmind.ui.logic.right"
        case .rightToLeft: return "org.xmind.ui.logic.left"
        case .topToBottom: return "org.xmind.ui.org-chart.down"
        case .bottomToTop: return "org.xmind.ui.org-chart.up"
        case .braceMap: return "org.xmind.ui.brace.right"
        case .treeChart: return "org.xmind.ui.tree.right"
        case .fishbone: return "org.xmind.ui.fishbone.leftHeaded"
        case .timeline: return "org.xmind.ui.timeline.horizontal"
        case .matrix: return "org.xmind.ui.matrix.row"
        }
    }

    /// Maps `XmindTopicMarker` to official Xmind markerId strings (`priority-1`, `task-oct`, `star-yellow`, etc.).
    public static func xmindMarkerId(for marker: XmindTopicMarker) -> String {
        switch marker {
        case .priority1: return "priority-1"
        case .priority2: return "priority-2"
        case .priority3: return "priority-3"
        case .priority4: return "priority-4"
        case .priority5: return "priority-5"
        case .task0: return "task-start"
        case .task25: return "task-quarter"
        case .task50: return "task-half"
        case .task75: return "task-3quar"
        case .task100: return "task-done"
        case .star: return "star-yellow"
        case .flag: return "flag-red"
        case .idea: return "symbol-idea"
        case .fire: return "symbol-attention"
        case .heart: return "symbol-heart"
        case .question: return "symbol-question"
        case .warning: return "symbol-exclam"
        case .check: return "symbol-right"
        }
    }

    /// Reverse maps official Xmind `markerId` back to `XmindTopicMarker`.
    public static func marker(fromXmindId raw: String) -> XmindTopicMarker? {
        let lower = raw.lowercased()
        if lower.contains("priority-1") { return .priority1 }
        if lower.contains("priority-2") { return .priority2 }
        if lower.contains("priority-3") { return .priority3 }
        if lower.contains("priority-4") { return .priority4 }
        if lower.contains("priority-5") { return .priority5 }
        if lower.contains("task-start") || lower == "task-0" { return .task0 }
        if lower.contains("task-quarter") || lower.contains("task-oct") { return .task25 }
        if lower.contains("task-half") { return .task50 }
        if lower.contains("task-3quar") || lower.contains("task-7oct") { return .task75 }
        if lower.contains("task-done") { return .task100 }
        if lower.contains("star") { return .star }
        if lower.contains("flag") { return .flag }
        if lower.contains("idea") { return .idea }
        if lower.contains("heart") { return .heart }
        if lower.contains("question") { return .question }
        if lower.contains("exclam") || lower.contains("warn") { return .warning }
        if lower.contains("right") || lower.contains("check") { return .check }
        if lower.contains("attention") || lower.contains("fire") { return .fire }
        return nil
    }

    /// Generates spec-compliant Xmind Zen/2024 `content.json` UTF-8 data representing the entire mind map.
    public static func renderXmindContentJSON(snapshot: XmindExportSnapshot) -> Data? {
        let nodeById = Dictionary(uniqueKeysWithValues: snapshot.graph.nodes.map { ($0.id, $0) })
        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        for edge in snapshot.graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
        }
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }
        var roots = snapshot.graph.nodes
            .filter { inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)
        if roots.isEmpty, let first = snapshot.graph.nodes.first?.id {
            roots = [first]
        }

        let boundaryByRoot = Dictionary(uniqueKeysWithValues: snapshot.boundaries.map { ($0.boundary.rootNodeId, $0.boundary) })
        let summaryByParent = Dictionary(uniqueKeysWithValues: snapshot.summaries.map { ($0.summary.parentNodeId, $0.summary) })
        let calloutByNode = Dictionary(uniqueKeysWithValues: snapshot.callouts.map { ($0.callout.nodeId, $0.callout) })

        var visited = Set<UUID>()
        func buildTopicDict(_ nodeId: UUID, isRoot: Bool = false) -> [String: Any] {
            visited.insert(nodeId)
            let node = nodeById[nodeId]
            var topic: [String: Any] = [
                "id": nodeId.uuidString,
                "class": "topic",
                "title": node?.displayTitle ?? "Untitled"
            ]
            if isRoot {
                topic["structureClass"] = xmindStructureClass(for: snapshot.direction)
            }
            if let snippet = node?.snippet, !snippet.isEmpty, !(node?.isLocked ?? false) {
                topic["notes"] = ["plain": ["content": snippet]]
            }
            if let href = snapshot.hyperlinkByNodeId[nodeId], !href.isEmpty {
                topic["href"] = href
            }
            if let marker = snapshot.markerByNodeId[nodeId] {
                topic["markers"] = [["markerId": xmindMarkerId(for: marker)]]
            }
            var topicLabels = snapshot.labelsByNodeId[nodeId] ?? []
            if let eq = snapshot.equationByNodeId[nodeId], !eq.isEmpty {
                topicLabels.append("fx: \(XmindLaTeXFormatter.prettyMath(eq))")
            }
            if !topicLabels.isEmpty {
                topic["labels"] = topicLabels
            }

            let childIds = (outMap[nodeId] ?? []).filter { !visited.contains($0) && nodeById[$0] != nil }
            var childrenObj: [String: Any] = [:]
            if !childIds.isEmpty {
                childrenObj["attached"] = childIds.map { buildTopicDict($0) }
            }
            if let callout = calloutByNode[nodeId] {
                childrenObj["callout"] = [[
                    "id": callout.id.uuidString,
                    "class": "topic",
                    "title": callout.text
                ]]
            }
            if let summary = summaryByParent[nodeId], !childIds.isEmpty {
                let sumTopicId = summary.id.uuidString
                topic["summaries"] = [[
                    "id": UUID().uuidString,
                    "range": "(0,\(max(0, childIds.count - 1)))",
                    "topicId": sumTopicId
                ]]
                childrenObj["summary"] = [[
                    "id": sumTopicId,
                    "class": "topic",
                    "title": summary.title
                ]]
            }
            if !childrenObj.isEmpty {
                topic["children"] = childrenObj
            }
            if let boundary = boundaryByRoot[nodeId] {
                topic["boundaries"] = [[
                    "id": boundary.id.uuidString,
                    "title": boundary.title,
                    "range": "(\(isRoot ? "0" : "0"),\(max(0, childIds.count - 1)))"
                ]]
            }
            return topic
        }

        let primaryRootDict: [String: Any]
        if let firstRoot = roots.first {
            var dict = buildTopicDict(firstRoot, isRoot: true)
            let detachedIds = roots.dropFirst().filter { !visited.contains($0) } + snapshot.graph.nodes.map(\.id).filter { !visited.contains($0) }
            if !detachedIds.isEmpty {
                var childrenObj = (dict["children"] as? [String: Any]) ?? [:]
                childrenObj["detached"] = detachedIds.map { buildTopicDict($0) }
                dict["children"] = childrenObj
            }
            primaryRootDict = dict
        } else {
            primaryRootDict = [
                "id": UUID().uuidString,
                "class": "topic",
                "title": "Aexus Mind Map",
                "structureClass": xmindStructureClass(for: snapshot.direction)
            ]
        }

        let relArray: [[String: Any]] = snapshot.relationships.map { r in
            [
                "id": r.relationship.id.uuidString,
                "end1Id": r.relationship.sourceNodeId.uuidString,
                "end2Id": r.relationship.targetNodeId.uuidString,
                "title": r.relationship.label
            ]
        }

        var sheet: [String: Any] = [
            "id": UUID().uuidString,
            "class": "sheet",
            "title": (primaryRootDict["title"] as? String) ?? "Aexus Map",
            "rootTopic": primaryRootDict,
            "topicPositioning": "fixed"
        ]
        if !relArray.isEmpty {
            sheet["relationships"] = relArray
        }

        return try? JSONSerialization.data(withJSONObject: [sheet], options: [.prettyPrinted, .sortedKeys])
    }

    /// Packages `content.json`, `metadata.json`, and `manifest.json` into a valid `.xmind` ZIP file using system `/usr/bin/zip`.
    public static func renderXmindArchiveData(snapshot: XmindExportSnapshot) -> Data? {
        guard let contentJSON = renderXmindContentJSON(snapshot: snapshot) else { return nil }
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("aexus-xmind-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try contentJSON.write(to: tempDir.appendingPathComponent("content.json"))

            let metadata: [String: Any] = [
                "creator": ["name": "Aexus Notes", "version": "2.0"],
                "activeSheetId": UUID().uuidString
            ]
            let metaData = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted])
            try metaData.write(to: tempDir.appendingPathComponent("metadata.json"))

            let manifest: [String: Any] = [
                "file-entries": [
                    "content.json": [:],
                    "metadata.json": [:]
                ]
            ]
            let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
            try manifestData.write(to: tempDir.appendingPathComponent("manifest.json"))

            let outURL = tempDir.appendingPathComponent("export.xmind")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.currentDirectoryURL = tempDir
            proc.arguments = ["-q", "-X", outURL.path, "content.json", "metadata.json", "manifest.json"]
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            return try Data(contentsOf: outURL)
        } catch {
            return nil
        }
    }

    /// Imports an official `.xmind` (Zen/2024 ZIP) file into an `XmindImportedWorkbook` tree!
    public static func importXmindArchive(data: Data) -> XmindImportedWorkbook? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("aexus-xmind-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }

        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let zipURL = tempDir.appendingPathComponent("input.xmind")
            try data.write(to: zipURL)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            proc.arguments = ["-q", "-o", zipURL.path, "content.json", "-d", tempDir.path]
            try proc.run()
            proc.waitUntilExit()

            let contentURL = tempDir.appendingPathComponent("content.json")
            guard fm.fileExists(atPath: contentURL.path) else { return nil }
            let jsonData = try Data(contentsOf: contentURL)
            return parseXmindContentJSON(jsonData)
        } catch {
            return nil
        }
    }

    /// Parses Xmind Zen/2024 `content.json` directly into `XmindImportedWorkbook`.
    public static func parseXmindContentJSON(_ data: Data) -> XmindImportedWorkbook? {
        guard let sheets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let firstSheet = sheets.first,
              let rootDict = firstSheet["rootTopic"] as? [String: Any] else {
            return nil
        }

        func parseTopic(_ dict: [String: Any]) -> XmindImportedTopic {
            let sourceId = (dict["id"] as? String) ?? UUID().uuidString
            let title = ((dict["title"] as? String) ?? "Untitled Topic").trimmingCharacters(in: .whitespacesAndNewlines)
            var noteText = ""
            if let notesObj = dict["notes"] as? [String: Any],
               let plainObj = notesObj["plain"] as? [String: Any],
               let content = plainObj["content"] as? String {
                noteText = content
            }
            var parsedMarker: XmindTopicMarker? = nil
            if let markers = dict["markers"] as? [[String: Any]],
               let firstId = markers.first?["markerId"] as? String {
                parsedMarker = marker(fromXmindId: firstId)
            }
            let labels = (dict["labels"] as? [String]) ?? []

            var calloutText: String? = nil
            var summaryTitle: String? = nil
            var children: [XmindImportedTopic] = []
            if let childrenObj = dict["children"] as? [String: Any] {
                if let attached = childrenObj["attached"] as? [[String: Any]] {
                    children.append(contentsOf: attached.map(parseTopic))
                }
                if let detached = childrenObj["detached"] as? [[String: Any]] {
                    children.append(contentsOf: detached.map(parseTopic))
                }
                if let callouts = childrenObj["callout"] as? [[String: Any]],
                   let firstCallout = callouts.first?["title"] as? String {
                    calloutText = firstCallout
                }
                if let summaries = childrenObj["summary"] as? [[String: Any]],
                   let firstSummary = summaries.first?["title"] as? String {
                    summaryTitle = firstSummary
                }
            }
            var boundaryTitle: String? = nil
            if let boundaries = dict["boundaries"] as? [[String: Any]],
               let firstBoundary = boundaries.first {
                boundaryTitle = (firstBoundary["title"] as? String) ?? "Group"
            }

            return XmindImportedTopic(
                sourceId: sourceId,
                title: title.isEmpty ? "Untitled Topic" : title,
                noteText: noteText,
                marker: parsedMarker,
                labels: labels,
                calloutText: calloutText,
                boundaryTitle: boundaryTitle,
                summaryTitle: summaryTitle,
                children: children
            )
        }

        let root = parseTopic(rootDict)
        var relationships: [XmindImportedWorkbook.ImportedRelationship] = []
        if let rels = firstSheet["relationships"] as? [[String: Any]] {
            for r in rels {
                if let s = r["end1Id"] as? String, let t = r["end2Id"] as? String {
                    let title = (r["title"] as? String) ?? "Related"
                    relationships.append(.init(sourceTopicId: s, targetTopicId: t, title: title))
                }
            }
        }
        let sheetTitle = (firstSheet["title"] as? String) ?? root.title
        return XmindImportedWorkbook(sheetTitle: sheetTitle, rootTopic: root, relationships: relationships)
    }

    // MARK: - 2. Authentic OPML 2.0 XML Export & Import

    /// Renders the mind map hierarchy into standard OPML 2.0 XML compatible with Xmind, OmniOutliner, and MindNode.
    public static func renderOPML(snapshot: XmindExportSnapshot, title: String = "Aexus Mind Map") -> String {
        let nodeById = Dictionary(uniqueKeysWithValues: snapshot.graph.nodes.map { ($0.id, $0) })
        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        for edge in snapshot.graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
        }
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }
        var roots = snapshot.graph.nodes
            .filter { inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)
        if roots.isEmpty, let first = snapshot.graph.nodes.first?.id {
            roots = [first]
        }

        func xmlEsc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&apos;")
        }

        var lines: [String] = [
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<opml version="2.0">"#,
            "  <head>",
            "    <title>\(xmlEsc(title))</title>",
            "  </head>",
            "  <body>"
        ]

        var visited = Set<UUID>()
        func emit(_ id: UUID, indent: Int) {
            guard visited.insert(id).inserted, let node = nodeById[id] else { return }
            let pad = String(repeating: "  ", count: indent)
            var attrs = #"text="\#(xmlEsc(node.displayTitle))""#
            if !node.isLocked, !node.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                attrs += #" _note="\#(xmlEsc(node.snippet))""#
            }
            let kids = (outMap[id] ?? []).filter { !visited.contains($0) && nodeById[$0] != nil }
            if kids.isEmpty {
                lines.append("\(pad)<outline \(attrs)/>")
            } else {
                lines.append("\(pad)<outline \(attrs)>")
                for kid in kids { emit(kid, indent: indent + 1) }
                lines.append("\(pad)</outline>")
            }
        }

        for r in roots { emit(r, indent: 2) }
        for node in snapshot.graph.nodes where !visited.contains(node.id) {
            emit(node.id, indent: 2)
        }

        lines.append("  </body>")
        lines.append("</opml>")
        return lines.joined(separator: "\n")
    }

    /// Parses standard OPML 2.0 XML into an `XmindImportedWorkbook` hierarchy using Foundation `XMLParser`.
    public static func importOPML(data: Data) -> XmindImportedWorkbook? {
        final class Delegate: NSObject, XMLParserDelegate {
            var docTitle: String = ""
            var readingTitle: Bool = false
            var stack: [XmindImportedTopic] = []
            var topLevel: [XmindImportedTopic] = []

            func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    readingTitle = true
                } else if lower == "outline" {
                    let text = (attributeDict["text"] ?? attributeDict["title"] ?? "Untitled").trimmingCharacters(in: .whitespacesAndNewlines)
                    let note = (attributeDict["_note"] ?? attributeDict["note"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    stack.append(XmindImportedTopic(title: text.isEmpty ? "Untitled" : text, noteText: note))
                }
            }

            func parser(_ parser: XMLParser, foundCharacters string: String) {
                if readingTitle { docTitle += string }
            }

            func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
                let lower = elementName.lowercased()
                if lower == "title" {
                    readingTitle = false
                } else if lower == "outline", let finished = stack.popLast() {
                    if stack.isEmpty {
                        topLevel.append(finished)
                    } else {
                        stack[stack.count - 1].children.append(finished)
                    }
                }
            }
        }

        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.topLevel.isEmpty else { return nil }

        let trimmedTitle = delegate.docTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if delegate.topLevel.count == 1, let single = delegate.topLevel.first {
            return XmindImportedWorkbook(sheetTitle: trimmedTitle.isEmpty ? single.title : trimmedTitle, rootTopic: single)
        }
        let syntheticRoot = XmindImportedTopic(
            title: trimmedTitle.isEmpty ? "Imported Outline" : trimmedTitle,
            children: delegate.topLevel
        )
        return XmindImportedWorkbook(sheetTitle: syntheticRoot.title, rootTopic: syntheticRoot)
    }
}
