import Foundation

/// Thread-safe SQLite repository managing `DrawioDiagram` boards and `DrawioNodeBinding` (1:1 / N:1 Node-to-Note links).
public final class DrawioRepository: @unchecked Sendable {
    public static let studioPreferencesMetadataKey = "drawio.studio_preferences.v1"

    public let database: DatabaseManager

    private static let objectTagRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<(?:UserObject|object)\b(?:"[^"]*"|'[^']*'|[^>"'])*>"#,
        options: [.caseInsensitive]
    )
    private static let noteAttrRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\baexusNoteId\s*=\s*(?:"([^"]*)"|'([^']*)')"#,
        options: [.caseInsensitive]
    )
    private static let labelAttrRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\blabel\s*=\s*(?:"([^"]*)"|'([^']*)')"#,
        options: [.caseInsensitive]
    )
    private static let hrMathRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?is)<hr\b[^>]*>\s*\$\$"#
    )
    private static let wildcardNoteBindingRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\s+aexusNoteId\s*=\s*(?:"[^"]*"|'[^']*')"#,
        options: [.caseInsensitive]
    )

    private static func makePreferencesEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makePreferencesDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    public init(database: DatabaseManager) {
        self.database = database
    }

    // MARK: - Studio Preferences (SQLite Metadata — Zero Schema Migration)

    public func fetchStudioPreferences() throws -> DrawioStudioPreferences {
        guard let data = try database.metadataValue(forKey: Self.studioPreferencesMetadataKey),
              !data.isEmpty else {
            return DrawioStudioPreferences()
        }
        return try Self.makePreferencesDecoder().decode(DrawioStudioPreferences.self, from: data)
    }

    public func saveStudioPreferences(_ preferences: DrawioStudioPreferences) throws {
        let data = try Self.makePreferencesEncoder().encode(preferences)
        try database.setMetadataValue(data, forKey: Self.studioPreferencesMetadataKey)
    }

    // MARK: - Diagrams CRUD

    public func fetchAllDiagrams() throws -> [DrawioDiagram] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, folder_id, title, xml_content, svg_preview, icon, accent_hex,
                       is_pinned, auto_bind_new_nodes, sync_edges_to_links,
                       node_count, edge_count, page_count, sort_order, created_at, updated_at, pad_folder_id
                FROM drawio_diagrams
                ORDER BY is_pinned DESC, sort_order ASC, updated_at DESC;
                """,
                map: Self.mapDiagram
            )
        }
    }

    public func fetchDiagram(id: UUID) throws -> DrawioDiagram? {
        try database.read { conn in
            try Self.fetchDiagram(id: id, on: conn)
        }
    }

    private static func fetchDiagram(id: UUID, on conn: DatabaseConnection) throws -> DrawioDiagram? {
        try conn.queryOne(
            """
            SELECT id, folder_id, title, xml_content, svg_preview, icon, accent_hex,
                   is_pinned, auto_bind_new_nodes, sync_edges_to_links,
                   node_count, edge_count, page_count, sort_order, created_at, updated_at, pad_folder_id
            FROM drawio_diagrams
            WHERE id = ?;
            """,
            params: [.uuid(id)],
            map: Self.mapDiagram
        )
    }

    @discardableResult
    public func createDiagram(
        title: String = "Untitled Diagram",
        folderId: UUID? = nil,
        xmlContent: String? = nil,
        svgPreview: String? = nil,
        icon: String = "square.on.circle",
        accentHex: String = "#F08705",
        isPinned: Bool = false,
        autoBindNewNodes: Bool = true,
        syncEdgesToNoteLinks: Bool = true,
        indexBindings: Bool = false
    ) throws -> DrawioDiagram {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? "Untitled Diagram" : trimmedTitle
        let now = Date()
        let content = try indexBindings ? xmlContent.map { try AexusCanvasDSL.readDrawioContent($0) } : nil

        return try database.inTransaction { conn in
            let nextOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM drawio_diagrams;")
            let effectiveFolderId: UUID?
            if let folderId {
                let exists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(folderId)]) > 0
                effectiveFolderId = exists ? folderId : nil
            } else {
                effectiveFolderId = nil
            }

            let diagram = DrawioDiagram(
                id: UUID(),
                folderId: effectiveFolderId,
                title: effectiveTitle,
                xmlContent: xmlContent ?? DrawioDiagram.blankXML(title: "Page-1"),
                svgPreview: svgPreview,
                icon: icon,
                accentHex: accentHex,
                isPinned: isPinned,
                autoBindNewNodes: autoBindNewNodes,
                syncEdgesToNoteLinks: syncEdgesToNoteLinks,
                nodeCount: content.map { $0.document.nodes.count + $0.document.groups.count } ?? 0,
                edgeCount: content?.document.edges.count ?? 0,
                pageCount: max(1, content?.document.pages.count ?? 1),
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertDiagram(diagram, on: conn)
            if let content {
                try Self.replaceBindings(Self.bindings(for: diagram.id, content: content), diagramId: diagram.id, now: now, on: conn)
            }
            return diagram
        }
    }

    @discardableResult
    public func saveDiagram(
        _ diagram: DrawioDiagram,
        preserveUpdatedAt: Bool = false,
        indexBindings: Bool = false
    ) throws -> DrawioDiagram {
        var updated = diagram
        let content = try indexBindings ? AexusCanvasDSL.readDrawioContent(diagram.xmlContent) : nil
        if let content {
            updated.nodeCount = content.document.nodes.count + content.document.groups.count
            updated.edgeCount = content.document.edges.count
            updated.pageCount = max(1, content.document.pages.count)
        }
        if !preserveUpdatedAt {
            updated.updatedAt = Date()
        }
        try database.inTransaction { conn in
            if let folderId = updated.folderId {
                let exists = try conn.scalarInt("SELECT COUNT(*) FROM folders WHERE id = ?;", params: [.uuid(folderId)]) > 0
                if !exists {
                    updated.folderId = nil
                }
            }
            try Self.upsertDiagram(updated, on: conn)
            if let content {
                try Self.replaceBindings(Self.bindings(for: updated.id, content: content), diagramId: updated.id, now: updated.updatedAt, on: conn)
            }
        }
        return updated
    }

    @discardableResult
    public func duplicateDiagram(id: UUID) throws -> DrawioDiagram {
        guard let source = try fetchDiagram(id: id) else {
            throw DatabaseError.invalidData("Diagram not found: \(id)")
        }
        let copyXML = AexusCanvasDSL.unpackDrawioPagesWithBindings(source.xmlContent)
        let sanitizedCopyXML = Self.stripNoteBindingsFromXML(copyXML, matchingNoteIds: nil)
        let now = Date()
        return try database.inTransaction { conn in
            let nextOrder = try conn.scalarInt("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM drawio_diagrams;")
            let copy = DrawioDiagram(
                id: UUID(),
                folderId: source.folderId,
                title: "\(source.title) Copy",
                xmlContent: sanitizedCopyXML,
                svgPreview: source.svgPreview,
                icon: source.icon,
                accentHex: source.accentHex,
                isPinned: false,
                autoBindNewNodes: source.autoBindNewNodes,
                syncEdgesToNoteLinks: source.syncEdgesToNoteLinks,
                nodeCount: source.nodeCount,
                edgeCount: source.edgeCount,
                pageCount: source.pageCount,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try Self.upsertDiagram(copy, on: conn)
            return copy
        }
    }

    /// Permanently scrubs deleted note IDs from `drawio_node_bindings` AND from `xml_content` across ALL stored diagrams
    /// so inactive diagrams never display ghost badges or resurrect permanently deleted notes via `nodesRestored`.
    public func stripDeletedNotesFromAllDiagrams(noteIds: [UUID]) throws {
        guard !noteIds.isEmpty else { return }
        try database.inTransaction { conn in
            try Self.stripDeletedNotesOnConnection(conn, noteIds: noteIds)
        }
    }

    internal static func stripDeletedNotesOnConnection(_ conn: DatabaseConnection, noteIds: [UUID]) throws {
        guard !noteIds.isEmpty else { return }
        let upperIds = Set(noteIds.map { $0.uuidString.uppercased() })
        let upperArray = Array(upperIds)
        let now = Date()
        var affectedDiagramIds = Set<UUID>()

        let chunkSize = 450
        var start = 0
        while start < upperArray.count {
            let end = min(start + chunkSize, upperArray.count)
            let slice = upperArray[start..<end]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let params = slice.map { SQLiteValue.text($0) }
            let ids = try conn.query(
                "SELECT DISTINCT diagram_id FROM drawio_node_bindings WHERE UPPER(note_id) IN (\(placeholders));",
                params: params
            ) { try $0.uuid(0) }
            affectedDiagramIds.formUnion(ids)
            try conn.run(
                "DELETE FROM drawio_node_bindings WHERE UPPER(note_id) IN (\(placeholders));",
                params: params
            )
            start = end
        }

        let rows = try conn.query("SELECT id, xml_content FROM drawio_diagrams;") { row -> (UUID, String) in
            (try row.uuid(0), row.string(1))
        }
        for (diagId, xml) in rows {
            let cleaned = Self.stripNoteBindingsFromXML(xml, matchingNoteIds: upperIds)
            let xmlChanged = (cleaned != xml)
            if xmlChanged || affectedDiagramIds.contains(diagId) {
                let preview = DrawioCompilerEngine.generatePreviewSVG(fromXML: cleaned)
                try conn.run(
                    """
                    UPDATE drawio_diagrams
                    SET xml_content = ?,
                        svg_preview = COALESCE(?, svg_preview),
                        node_count = (SELECT COUNT(*) FROM drawio_node_bindings WHERE diagram_id = ?),
                        updated_at = CASE WHEN ? = 1 THEN ? ELSE updated_at END
                    WHERE id = ?;
                    """,
                    params: [
                        .text(cleaned),
                        .optionalText(preview),
                        .uuid(diagId),
                        .int(xmlChanged ? 1 : 0),
                        .date(now),
                        .uuid(diagId)
                    ]
                )
            }
        }
    }

    /// Scrubs projected `data-aexus-spec` summaries and `<hr>$$LaTeX$$` blocks from `xml_content` AND refreshes `svg_preview`
    /// across ALL stored diagrams (both active and inactive, even before `DrawioStudioStore` is bootstrapped) whenever notes are locked.
    public func redactLockedNotesInAllDiagrams(noteIds: [UUID]) throws {
        guard !noteIds.isEmpty else { return }
        try database.inTransaction { conn in
            try Self.redactLockedNotesOnConnection(conn, noteIds: noteIds)
        }
    }

    internal static func redactLockedNotesOnConnection(_ conn: DatabaseConnection, noteIds: [UUID]) throws {
        guard !noteIds.isEmpty else { return }
        let upperIds = Set(noteIds.map { $0.uuidString.uppercased() })
        let upperArray = Array(upperIds)
        let now = Date()
        var boundDiagramIds = Set<UUID>()

        let chunkSize = 450
        var start = 0
        while start < upperArray.count {
            let end = min(start + chunkSize, upperArray.count)
            let slice = upperArray[start..<end]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let ids = try conn.query(
                "SELECT DISTINCT diagram_id FROM drawio_node_bindings WHERE UPPER(note_id) IN (\(placeholders));",
                params: slice.map { .text($0) }
            ) { try $0.uuid(0) }
            boundDiagramIds.formUnion(ids)
            start = end
        }

        let rows = try conn.query("SELECT id, xml_content FROM drawio_diagrams;") { row -> (UUID, String) in
            (try row.uuid(0), row.string(1))
        }
        for (diagId, xml) in rows {
            let redactedXML = Self.redactProjectedSpecFromXML(xml, matchingNoteIds: upperIds)
            let xmlChanged = (redactedXML != xml)
            if xmlChanged || boundDiagramIds.contains(diagId) {
                let safeSVG = DrawioCompilerEngine.generatePreviewSVG(fromXML: redactedXML)
                try conn.run(
                    """
                    UPDATE drawio_diagrams
                    SET xml_content = ?,
                        svg_preview = ?,
                        updated_at = CASE WHEN ? = 1 THEN ? ELSE updated_at END
                    WHERE id = ?;
                    """,
                    params: [
                        .text(redactedXML),
                        .optionalText(safeSVG),
                        .int(xmlChanged ? 1 : 0),
                        .date(now),
                        .uuid(diagId)
                    ]
                )
            }
        }
    }

    /// Strips projected `data-aexus-spec="1"` subtitles and `<hr>$$...$$` formulas from `<UserObject>` / `<object>` tags
    /// bound to `matchingNoteIds` (uppercased UUID strings), keeping only the primary note title in `<b>...</b>`.
    public static func redactProjectedSpecFromXML(_ xml: String, matchingNoteIds: Set<String>) -> String {
        guard !matchingNoteIds.isEmpty,
              xml.range(of: "aexusNoteId", options: .caseInsensitive) != nil,
              let tagRegex = objectTagRegex,
              let noteAttrRegex = noteAttrRegex,
              let labelAttrRegex = labelAttrRegex,
              let hrMathRegex = hrMathRegex else {
            return xml
        }

        var working = xml
        let fullNS = working as NSString
        let matches = tagRegex.matches(in: working, options: [], range: NSRange(location: 0, length: fullNS.length)).reversed()

        for match in matches {
            guard let tagRange = Range(match.range, in: working) else { continue }
            let tagStr = String(working[tagRange])
            let tagNS = tagStr as NSString
            let localFull = NSRange(location: 0, length: tagNS.length)

            guard let nidMatch = noteAttrRegex.firstMatch(in: tagStr, options: [], range: localFull) else { continue }
            let rawNid: String
            if nidMatch.range(at: 1).location != NSNotFound {
                rawNid = tagNS.substring(with: nidMatch.range(at: 1))
            } else if nidMatch.range(at: 2).location != NSNotFound {
                rawNid = tagNS.substring(with: nidMatch.range(at: 2))
            } else {
                continue
            }
            let normalizedNid = rawNid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard matchingNoteIds.contains(normalizedNid) else { continue }

            guard let lblMatch = labelAttrRegex.firstMatch(in: tagStr, options: [], range: localFull),
                  let attrSubRange = Range(lblMatch.range, in: tagStr) else {
                continue
            }
            let encodedLabel: String
            if lblMatch.range(at: 1).location != NSNotFound {
                encodedLabel = tagNS.substring(with: lblMatch.range(at: 1))
            } else if lblMatch.range(at: 2).location != NSNotFound {
                encodedLabel = tagNS.substring(with: lblMatch.range(at: 2))
            } else {
                continue
            }

            let decodedHTML = DrawioLabelSanitizer.decodeHTMLEntities(encodedLabel)
            let hasSpecDiv = decodedHTML.range(of: "data-aexus-spec", options: .caseInsensitive) != nil
            let decodedNS = decodedHTML as NSString
            let hasHrMath = hrMathRegex.firstMatch(
                in: decodedHTML,
                options: [],
                range: NSRange(location: 0, length: decodedNS.length)
            ) != nil
            guard hasSpecDiv || hasHrMath else { continue }

            let primaryTitle = DrawioLabelSanitizer.primaryNoteTitle(from: decodedHTML)
            let safeTitle = primaryTitle.isEmpty ? "Locked Note" : primaryTitle
            let scrubbedHTML = "<b>\(DrawioLabelSanitizer.escapeHTMLText(safeTitle))</b>"
            let replacementAttr = "label=\"\(DrawioLabelSanitizer.escapeXMLAttribute(scrubbedHTML))\""

            var updatedTag = tagStr
            updatedTag.replaceSubrange(attrSubRange, with: replacementAttr)
            working.replaceSubrange(tagRange, with: updatedTag)
        }

        return working
    }

    /// Updates cached `node_count` and `edge_count` for a diagram without touching `updated_at` or bindings.
    public func updateCachedMetrics(diagramId: UUID, nodeCount: Int, edgeCount: Int) throws {
        try database.inTransaction { conn in
            try conn.run(
                """
                UPDATE drawio_diagrams
                SET node_count = ?, edge_count = ?
                WHERE id = ?;
                """,
                params: [
                    .int(Int64(max(0, nodeCount))),
                    .int(Int64(max(0, edgeCount))),
                    .uuid(diagramId)
                ]
            )
        }
    }

    /// Counts countable vertices and edges in Draw.io XML, matching `PostConfig.js`'s `_extractAllBindingsAndEdges`.
    /// Returns `nil` when `xml` is empty, unparseable, or contains no `<root>` graph model (so callers preserve stored counts).
    public static func countXMLVerticesAndEdges(in xml: String) -> (nodes: Int, edges: Int)? {
        guard !xml.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let unpacked = AexusCanvasDSL.unpackDrawioPagesWithBindings(xml)
        guard let doc = try? XMLDocument(xmlString: unpacked, options: []),
              let root = doc.rootElement() else {
            return nil
        }
        let rootElements = ((try? root.nodes(forXPath: ".//root")) ?? []).compactMap { $0 as? XMLElement }
        guard !rootElements.isEmpty else { return nil }

        var totalVertices = 0
        var totalEdges = 0

        for rootEl in rootElements {
            let allElements = ((try? rootEl.nodes(forXPath: ".//*")) ?? []).compactMap { $0 as? XMLElement }
            var layerIds: Set<String> = ["1"]
            for el in allElements where el.name == "mxCell" && el.attribute(forName: "parent")?.stringValue == "0" {
                if let lid = el.attribute(forName: "id")?.stringValue, !lid.isEmpty, lid != "0" {
                    layerIds.insert(lid)
                }
            }

            for el in allElements {
                let tagName = el.name ?? ""
                if tagName == "UserObject" || tagName == "object" {
                    guard let innerCell = el.elements(forName: "mxCell").first else { continue }
                    if innerCell.attribute(forName: "vertex")?.stringValue == "1" {
                        let nid = el.attribute(forName: "aexusNoteId")?.stringValue?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if isCountableXMLVertex(innerCell, hasBoundNote: !nid.isEmpty, layerIds: layerIds) {
                            totalVertices += 1
                        }
                    } else if innerCell.attribute(forName: "edge")?.stringValue == "1" {
                        totalEdges += 1
                    }
                } else if tagName == "mxCell" {
                    let parentTag = (el.parent as? XMLElement)?.name ?? ""
                    if parentTag == "UserObject" || parentTag == "object" {
                        continue
                    }
                    if el.attribute(forName: "vertex")?.stringValue == "1" {
                        if isCountableXMLVertex(el, hasBoundNote: false, layerIds: layerIds) {
                            totalVertices += 1
                        }
                    } else if el.attribute(forName: "edge")?.stringValue == "1" {
                        totalEdges += 1
                    }
                }
            }
        }

        return (nodes: totalVertices, edges: totalEdges)
    }

    private static func isTextCaptionCellStyle(_ style: String) -> Bool {
        let isTextPrimitive = style.hasPrefix("text;") || style.contains(";text;") || style.contains("text=1")
        let hasNoBox = style.contains("strokeColor=none") && style.contains("fillColor=none")
        return isTextPrimitive && hasNoBox
    }

    private static func isCountableXMLVertex(
        _ mxCell: XMLElement,
        hasBoundNote: Bool,
        layerIds: Set<String>
    ) -> Bool {
        guard mxCell.attribute(forName: "vertex")?.stringValue == "1" else { return false }
        let id = mxCell.attribute(forName: "id")?.stringValue ?? ""
        let parentId = mxCell.attribute(forName: "parent")?.stringValue ?? ""
        if id == "0" || id == "1" || id == "__figure_title__" || parentId == "0" {
            return false
        }
        if let firstGeo = mxCell.elements(forName: "mxGeometry").first,
           firstGeo.attribute(forName: "relative")?.stringValue == "1" {
            return false
        }
        let style = mxCell.attribute(forName: "style")?.stringValue ?? ""
        if style.contains("part=1")
            || style.contains("childLayout=")
            || style.contains("portConstraint=")
            || style.contains("shape=line")
            || style.contains("shape=partialRectangle") {
            return false
        }
        if hasBoundNote { return true }
        if isTextCaptionCellStyle(style) {
            return parentId.isEmpty || parentId == "1" || layerIds.contains(parentId)
        }
        return true
    }

    /// Strips `aexusNoteId="..."` attributes from Draw.io XML (all bindings when `matchingNoteIds == nil`, or only matching UUIDs).
    public static func stripNoteBindingsFromXML(_ xml: String, matchingNoteIds: Set<String>?) -> String {
        guard xml.range(of: "aexusNoteId", options: .caseInsensitive) != nil else { return xml }
        let regex: NSRegularExpression?
        if let matchingNoteIds {
            guard !matchingNoteIds.isEmpty else { return xml }
            let joined = matchingNoteIds
                .map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: "|")
            let pattern = #"\s+aexusNoteId\s*=\s*(?:"\s*(?:"# + joined + #")\s*"|'\s*(?:"# + joined + #")\s*')"#
            regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        } else {
            regex = wildcardNoteBindingRegex
        }
        guard let regex else { return xml }
        let ns = xml as NSString
        return regex.stringByReplacingMatches(
            in: xml,
            options: [],
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
    }

    public func deleteDiagram(id: UUID) throws {
        try database.inTransaction { conn in
            try conn.run("DELETE FROM drawio_node_bindings WHERE diagram_id = ?;", params: [.uuid(id)])
            try conn.run("DELETE FROM drawio_diagrams WHERE id = ?;", params: [.uuid(id)])
        }
    }

    /// Atomically updates `sort_order` across diagrams according to `orderedIds` (preserving relative order for any
    /// remaining diagrams not included in `orderedIds` and without mutating `updated_at`).
    public func reorderDiagrams(orderedIds: [UUID]) throws {
        guard !orderedIds.isEmpty else { return }
        try database.inTransaction { conn in
            let existingOrdered = try conn.query(
                """
                SELECT id
                FROM drawio_diagrams
                ORDER BY is_pinned DESC, sort_order ASC, updated_at DESC;
                """
            ) { try $0.uuid(0) }
            guard !existingOrdered.isEmpty else { return }

            let existingSet = Set(existingOrdered)
            var seen = Set<UUID>()
            var finalOrder: [UUID] = []
            finalOrder.reserveCapacity(existingOrdered.count)

            for id in orderedIds where existingSet.contains(id) {
                if seen.insert(id).inserted {
                    finalOrder.append(id)
                }
            }
            for id in existingOrdered where seen.insert(id).inserted {
                finalOrder.append(id)
            }

            for (index, id) in finalOrder.enumerated() {
                try conn.run(
                    "UPDATE drawio_diagrams SET sort_order = ? WHERE id = ?;",
                    params: [.int(Int64(index)), .uuid(id)]
                )
            }
        }
    }

    // MARK: - Node <-> Note Bindings & Reverse Backlink Index

    /// Atomically replaces all `(pageId, cellId) -> noteId` bindings for `diagramId` and updates diagram metrics/XML/SVG.
    public func saveDiagramSnapshotAndBindings(
        diagramId: UUID,
        xmlContent: String,
        svgPreview: String?,
        nodeCount: Int,
        edgeCount: Int,
        pageCount: Int,
        bindings: [DrawioNodeBinding]
    ) throws {
        try saveDiagramSnapshotAndBindings(
            diagramId: diagramId, xmlContent: xmlContent, svgPreview: svgPreview,
            nodeCount: nodeCount, edgeCount: edgeCount, pageCount: pageCount,
            bindings: bindings, requiresExistingDiagram: false
        )
    }

    /// A checked flush cannot report persistence when its diagram row no longer exists.
    public func saveDiagramSnapshotAndBindingsChecked(
        diagramId: UUID,
        xmlContent: String,
        svgPreview: String?,
        nodeCount: Int,
        edgeCount: Int,
        pageCount: Int,
        bindings: [DrawioNodeBinding]
    ) throws {
        try saveDiagramSnapshotAndBindings(
            diagramId: diagramId, xmlContent: xmlContent, svgPreview: svgPreview,
            nodeCount: nodeCount, edgeCount: edgeCount, pageCount: pageCount,
            bindings: bindings, requiresExistingDiagram: true
        )
    }

    private func saveDiagramSnapshotAndBindings(
        diagramId: UUID,
        xmlContent: String,
        svgPreview: String?,
        nodeCount: Int,
        edgeCount: Int,
        pageCount: Int,
        bindings: [DrawioNodeBinding],
        requiresExistingDiagram: Bool
    ) throws {
        let now = Date()
        try database.inTransaction { conn in
            let updatedRows = try conn.run(
                """
                UPDATE drawio_diagrams
                SET xml_content = ?,
                    svg_preview = COALESCE(?, svg_preview),
                    node_count = ?,
                    edge_count = ?,
                    page_count = ?,
                    updated_at = ?
                WHERE id = ?;
                """,
                params: [
                    .text(xmlContent),
                    .optionalText(svgPreview),
                    .int(Int64(max(0, nodeCount))),
                    .int(Int64(max(0, edgeCount))),
                    .int(Int64(max(1, pageCount))),
                    .date(now),
                    .uuid(diagramId)
                ]
            )
            if requiresExistingDiagram && updatedRows != 1 {
                throw DatabaseError.invalidData(
                    "Diagram snapshot update affected \(updatedRows) rows; expected one for \(diagramId)."
                )
            }

            try Self.replaceBindings(bindings, diagramId: diagramId, now: now, on: conn)
        }
    }

    private static func bindings(
        for diagramId: UUID,
        content: AexusCanvasDSL.ParsedDrawioContent
    ) -> [DrawioNodeBinding] {
        let pageNames = Dictionary(uniqueKeysWithValues: content.document.pages.map { ($0.id, $0.name) })
        return content.shapes.compactMap { shape in
            guard let noteId = shape.noteId else { return nil }
            return DrawioNodeBinding(diagramId: diagramId, pageId: shape.pageId, pageName: pageNames[shape.pageId] ?? shape.pageId,
                                     cellId: shape.cellId, cellLabel: shape.label, noteId: noteId)
        }
    }

    public func shapeLabel(diagramId: UUID, pageId: String, cellId: String) throws -> String? {
        guard let diagram = try fetchDiagram(id: diagramId) else { return nil }
        return try AexusCanvasDSL.readDrawioContent(diagram.xmlContent).shapes.first {
            $0.pageId == pageId && $0.cellId == cellId
        }?.label
    }

    private static func replaceBindings(
        _ bindings: [DrawioNodeBinding],
        diagramId: UUID,
        now: Date,
        on conn: DatabaseConnection
    ) throws {
        try conn.run("DELETE FROM drawio_node_bindings WHERE diagram_id = ?;", params: [.uuid(diagramId)])
        guard !bindings.isEmpty else { return }

        let uniqueNoteIds = Array(Set(bindings.map(\.noteId)))
        var validNoteIds = Set<UUID>()
        let chunkSize = 450
        var start = 0
        while start < uniqueNoteIds.count {
            let end = min(start + chunkSize, uniqueNoteIds.count)
            let slice = uniqueNoteIds[start..<end]
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            let found = try conn.query(
                "SELECT id FROM notes WHERE id IN (\(placeholders));",
                params: slice.map { .uuid($0) }
            ) { try $0.uuid(0) }
            validNoteIds.formUnion(found)
            start = end
        }

        for binding in bindings where validNoteIds.contains(binding.noteId) {
            var normalized = binding
            normalized.diagramId = diagramId
            normalized.updatedAt = now
            try Self.insertBinding(normalized, on: conn)
        }
    }

    @discardableResult
    public func setNoteBinding(
        diagramId: UUID,
        pageId: String,
        cellId: String,
        noteId: UUID?
    ) throws -> DrawioDiagram {
        try database.inTransaction { conn in
            guard var diagram = try Self.fetchDiagram(id: diagramId, on: conn) else {
                throw DatabaseError.invalidData("Diagram not found: \(diagramId)")
            }
            let otherBindings = try Self.fetchBindings(forDiagram: diagramId, on: conn).filter {
                $0.pageId != pageId || $0.cellId != cellId
            }
            diagram.xmlContent = try AexusCanvasDSL.settingDrawioNote(noteId, pageId: pageId, cellId: cellId, in: diagram.xmlContent)
            let content = try AexusCanvasDSL.readDrawioContent(diagram.xmlContent, noteBindings: otherBindings)
            diagram.updatedAt = Date()
            try Self.upsertDiagram(diagram, on: conn)
            try Self.replaceBindings(Self.bindings(for: diagramId, content: content), diagramId: diagramId, now: diagram.updatedAt, on: conn)
            return diagram
        }
    }

    public func fetchBindings(forDiagram diagramId: UUID) throws -> [DrawioNodeBinding] {
        try database.read { conn in
            try Self.fetchBindings(forDiagram: diagramId, on: conn)
        }
    }

    private static func fetchBindings(forDiagram diagramId: UUID, on conn: DatabaseConnection) throws -> [DrawioNodeBinding] {
        try conn.query(
            """
            SELECT diagram_id, page_id, page_name, cell_id, cell_label, note_id, updated_at
            FROM drawio_node_bindings
            WHERE diagram_id = ?
            ORDER BY page_name ASC, cell_label ASC;
            """,
            params: [.uuid(diagramId)],
            map: Self.mapBinding
        )
    }

    public func fetchAllBindings() throws -> [DrawioNodeBinding] {
        try database.read { conn in
            try conn.query(
                """
                SELECT diagram_id, page_id, page_name, cell_id, cell_label, note_id, updated_at
                FROM drawio_node_bindings
                ORDER BY updated_at DESC;
                """,
                map: Self.mapBinding
            )
        }
    }

    public func fetchBindingNoteSearchText() throws -> [UUID: (title: String, snippet: String)] {
        try database.read { conn in
            let rows = try conn.query(
                """
                SELECT DISTINCT n.id, n.title, n.snippet
                FROM drawio_node_bindings b
                JOIN notes n ON n.id = b.note_id
                WHERE n.is_deleted = 0 AND n.is_locked = 0;
                """
            ) { row in
                (try row.uuid(0), (title: row.string(1), snippet: row.string(2)))
            }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    /// Returns all Draw.io diagrams, pages, and cells referencing `noteId` (for Note Inspector & Editor header badges).
    public func fetchDiagramBacklinks(forNote noteId: UUID) throws -> [DrawioNoteBacklink] {
        try database.read { conn in
            try Self.fetchDiagramBacklinks(forNote: noteId, on: conn)
        }
    }

    internal static func fetchDiagramBacklinks(forNote noteId: UUID, on conn: DatabaseConnection) throws -> [DrawioNoteBacklink] {
        try conn.query(
            """
            SELECT d.id, d.title, d.icon, d.accent_hex, d.svg_preview,
                   b.page_id, b.page_name, b.cell_id, b.cell_label, b.note_id, b.updated_at
            FROM drawio_node_bindings b
            JOIN drawio_diagrams d ON d.id = b.diagram_id
            WHERE b.note_id = ?
            ORDER BY d.is_pinned DESC, d.updated_at DESC, b.page_name ASC;
            """,
            params: [.uuid(noteId)]
        ) { row in
            DrawioNoteBacklink(
                diagramId: try row.uuid(0),
                diagramTitle: row.string(1),
                diagramIcon: row.string(2),
                diagramAccentHex: row.string(3),
                svgPreview: row.optionalString(4),
                pageId: row.string(5),
                pageName: row.string(6),
                cellId: row.string(7),
                cellLabel: row.string(8),
                noteId: try row.uuid(9),
                updatedAt: row.date(10)
            )
        }
    }

    public func restoreAll(diagrams: [DrawioDiagram], bindings: [DrawioNodeBinding]) throws {
        try database.inTransaction { conn in
            try conn.execute("DELETE FROM drawio_node_bindings;")
            try conn.execute("DELETE FROM drawio_diagrams;")
            let validFolders = Set(try conn.query("SELECT id FROM folders;") { try $0.uuid(0) })
            let validNotes = Set(try conn.query("SELECT id FROM notes;") { try $0.uuid(0) })

            for var diag in diagrams {
                if let fid = diag.folderId, !validFolders.contains(fid) {
                    diag.folderId = nil
                }
                try Self.upsertDiagram(diag, on: conn)
            }
            let validDiagrams = Set(diagrams.map(\.id))
            for binding in bindings where validDiagrams.contains(binding.diagramId) && validNotes.contains(binding.noteId) {
                try Self.insertBinding(binding, on: conn)
            }
        }
    }

    // MARK: - Internal SQL Helpers & Mappers

    internal static func upsertDiagram(_ d: DrawioDiagram, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO drawio_diagrams (
                id, folder_id, title, xml_content, svg_preview, icon, accent_hex,
                is_pinned, auto_bind_new_nodes, sync_edges_to_links,
                node_count, edge_count, page_count, sort_order, created_at, updated_at, pad_folder_id
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                folder_id = excluded.folder_id,
                title = excluded.title,
                xml_content = excluded.xml_content,
                svg_preview = excluded.svg_preview,
                icon = excluded.icon,
                accent_hex = excluded.accent_hex,
                is_pinned = excluded.is_pinned,
                auto_bind_new_nodes = excluded.auto_bind_new_nodes,
                sync_edges_to_links = excluded.sync_edges_to_links,
                node_count = excluded.node_count,
                edge_count = excluded.edge_count,
                page_count = excluded.page_count,
                sort_order = excluded.sort_order,
                updated_at = excluded.updated_at,
                pad_folder_id = excluded.pad_folder_id;
            """,
            params: [
                .uuid(d.id),
                .optionalUUID(d.folderId),
                .text(d.title),
                .text(d.xmlContent),
                .optionalText(d.svgPreview),
                .text(d.icon),
                .text(d.accentHex),
                .bool(d.isPinned),
                .bool(d.autoBindNewNodes),
                .bool(d.syncEdgesToNoteLinks),
                .int(Int64(max(0, d.nodeCount))),
                .int(Int64(max(0, d.edgeCount))),
                .int(Int64(max(1, d.pageCount))),
                .int(Int64(d.sortOrder)),
                .date(d.createdAt),
                .date(d.updatedAt),
                .optionalUUID(d.padFolderId)
            ]
        )
    }

    internal static func insertBinding(_ b: DrawioNodeBinding, on conn: DatabaseConnection) throws {
        try conn.run(
            """
            INSERT INTO drawio_node_bindings (
                diagram_id, page_id, page_name, cell_id, cell_label, note_id, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(diagram_id, page_id, cell_id) DO UPDATE SET
                page_name = excluded.page_name,
                cell_label = excluded.cell_label,
                note_id = excluded.note_id,
                updated_at = excluded.updated_at;
            """,
            params: [
                .uuid(b.diagramId),
                .text(b.pageId),
                .text(b.pageName),
                .text(b.cellId),
                .text(b.cellLabel),
                .uuid(b.noteId),
                .date(b.updatedAt)
            ]
        )
    }

    private static func mapDiagram(_ row: SQLiteRow) throws -> DrawioDiagram {
        DrawioDiagram(
            id: try row.uuid(0),
            folderId: row.optionalUUID(1),
            padFolderId: row.optionalUUID(16),
            title: row.string(2),
            xmlContent: row.string(3),
            svgPreview: row.optionalString(4),
            icon: row.string(5),
            accentHex: row.string(6),
            isPinned: row.bool(7),
            autoBindNewNodes: row.bool(8),
            syncEdgesToNoteLinks: row.bool(9),
            nodeCount: row.int(10),
            edgeCount: row.int(11),
            pageCount: max(1, row.int(12)),
            sortOrder: row.int(13),
            createdAt: row.date(14),
            updatedAt: row.date(15)
        )
    }

    private static func mapBinding(_ row: SQLiteRow) throws -> DrawioNodeBinding {
        DrawioNodeBinding(
            diagramId: try row.uuid(0),
            pageId: row.string(1),
            pageName: row.string(2),
            cellId: row.string(3),
            cellLabel: row.string(4),
            noteId: try row.uuid(5),
            updatedAt: row.date(6)
        )
    }

    // MARK: - Decoupled Pad-Owned Notes (`drawio_detached_notes`)

    private static let detachedEncoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        return enc
    }()

    private static let detachedDecoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return dec
    }()

    public func fetchDetachedNote(id: UUID) throws -> DrawioDetachedNote? {
        try database.read { conn in
            try conn.queryOne(
                """
                SELECT id, diagram_id, title, document_json, created_at, updated_at
                FROM drawio_detached_notes
                WHERE id = ?;
                """,
                params: [.uuid(id)]
            ) { row in
                try Self.mapDetachedNote(row)
            }
        }
    }

    public func fetchDetachedNotes(forDiagram diagramId: UUID) throws -> [DrawioDetachedNote] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, diagram_id, title, document_json, created_at, updated_at
                FROM drawio_detached_notes
                WHERE diagram_id = ?
                ORDER BY created_at ASC;
                """,
                params: [.uuid(diagramId)]
            ) { row in
                try Self.mapDetachedNote(row)
            }
        }
    }

    @discardableResult
    public func createDetachedNote(
        id: UUID = UUID(),
        diagramId: UUID,
        title: String,
        initialBody: String = ""
    ) throws -> DrawioDetachedNote {
        let now = Date()
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmed.isEmpty ? L10n.t("节点笔记", "Node Note") : trimmed
        let initialText = initialBody.isEmpty ? resolvedTitle + "\n" : "\(resolvedTitle)\n\(initialBody)"
        let note = DrawioDetachedNote(
            id: id,
            diagramId: diagramId,
            title: resolvedTitle,
            document: NoteDocument.fromPlainText(initialText),
            createdAt: now,
            updatedAt: now
        )
        return try saveDetachedNote(note)
    }

    @discardableResult
    public func saveDetachedNote(_ note: DrawioDetachedNote) throws -> DrawioDetachedNote {
        var updated = note
        updated.updatedAt = Date()
        let extracted = updated.document.extractedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extracted.isEmpty {
            updated.title = extracted
        }
        let docData = try Self.detachedEncoder.encode(updated.document)
        let docJSON = String(decoding: docData, as: UTF8.self)
        try database.perform { conn in
            try conn.run(
                """
                INSERT INTO drawio_detached_notes (id, diagram_id, title, document_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    document_json = excluded.document_json,
                    updated_at = excluded.updated_at;
                """,
                params: [
                    .uuid(updated.id),
                    .uuid(updated.diagramId),
                    .text(updated.title),
                    .text(docJSON),
                    .date(updated.createdAt),
                    .date(updated.updatedAt)
                ]
            )
        }
        return updated
    }

    public func deleteDetachedNote(id: UUID) throws {
        try database.perform { conn in
            try conn.run("DELETE FROM drawio_detached_notes WHERE id = ?;", params: [.uuid(id)])
        }
    }

    private static func mapDetachedNote(_ row: SQLiteRow) throws -> DrawioDetachedNote {
        let docJSON = row.string(3)
        let doc = (try? detachedDecoder.decode(NoteDocument.self, from: Data(docJSON.utf8)))
            ?? NoteDocument.fromPlainText("")
        return DrawioDetachedNote(
            id: try row.uuid(0),
            diagramId: try row.uuid(1),
            title: row.string(2),
            document: doc,
            createdAt: row.date(4),
            updatedAt: row.date(5)
        )
    }

    // MARK: - Dedicated Pad Sidebar Folders (`drawio_folders`)

    public func fetchAllPadFolders() throws -> [DrawioFolder] {
        try database.read { conn in
            try conn.query(
                """
                SELECT id, name, parent_id, sort_order, created_at, updated_at
                FROM drawio_folders
                ORDER BY sort_order ASC, created_at ASC;
                """
            ) { row in
                DrawioFolder(
                    id: try row.uuid(0),
                    name: row.string(1),
                    parentId: row.optionalUUID(2),
                    sortOrder: row.int(3),
                    createdAt: row.date(4),
                    updatedAt: row.date(5)
                )
            }
        }
    }

    @discardableResult
    public func createPadFolder(name: String, parentId: UUID? = nil) throws -> DrawioFolder {
        let now = Date()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? L10n.t("新建文件夹", "New Folder") : trimmed
        return try database.inTransaction { conn in
            let nextOrder = try conn.scalarInt(
                "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM drawio_folders WHERE parent_id IS ?;",
                params: [.optionalUUID(parentId)]
            )
            let folder = DrawioFolder(
                id: UUID(),
                name: resolvedName,
                parentId: parentId,
                sortOrder: nextOrder,
                createdAt: now,
                updatedAt: now
            )
            try conn.run(
                """
                INSERT INTO drawio_folders (id, name, parent_id, sort_order, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                params: [
                    .uuid(folder.id),
                    .text(folder.name),
                    .optionalUUID(folder.parentId),
                    .int(Int64(folder.sortOrder)),
                    .date(folder.createdAt),
                    .date(folder.updatedAt)
                ]
            )
            return folder
        }
    }

    public func renamePadFolder(id: UUID, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try database.perform { conn in
            try conn.run(
                "UPDATE drawio_folders SET name = ?, updated_at = ? WHERE id = ?;",
                params: [.text(trimmed), .date(Date()), .uuid(id)]
            )
        }
    }

    public func movePadFolder(id: UUID, toParent parentId: UUID?) throws {
        guard id != parentId else { return }
        try database.inTransaction { conn in
            var cursor = parentId
            while let current = cursor {
                if current == id { return }
                cursor = try conn.queryOne(
                    "SELECT parent_id FROM drawio_folders WHERE id = ?;",
                    params: [.uuid(current)]
                ) { $0.optionalUUID(0) } ?? nil
            }
            try conn.run(
                "UPDATE drawio_folders SET parent_id = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalUUID(parentId), .date(Date()), .uuid(id)]
            )
        }
    }

    public func deletePadFolder(id: UUID) throws {
        try database.inTransaction { conn in
            let parentId: UUID? = try conn.queryOne(
                "SELECT parent_id FROM drawio_folders WHERE id = ?;",
                params: [.uuid(id)]
            ) { $0.optionalUUID(0) } ?? nil

            var allIds: [UUID] = [id]
            var queue: [UUID] = [id]
            while !queue.isEmpty {
                let current = queue.removeFirst()
                let children: [UUID] = try conn.query(
                    "SELECT id FROM drawio_folders WHERE parent_id = ?;",
                    params: [.uuid(current)]
                ) { try $0.uuid(0) }
                allIds.append(contentsOf: children)
                queue.append(contentsOf: children)
            }
            for fid in allIds {
                try conn.run(
                    "UPDATE drawio_diagrams SET pad_folder_id = ?, updated_at = ? WHERE pad_folder_id = ?;",
                    params: [.optionalUUID(parentId), .date(Date()), .uuid(fid)]
                )
            }
            try conn.run("DELETE FROM drawio_folders WHERE id = ?;", params: [.uuid(id)])
        }
    }

    public func moveDiagram(id: UUID, toPadFolder padFolderId: UUID?) throws {
        try database.perform { conn in
            try conn.run(
                "UPDATE drawio_diagrams SET pad_folder_id = ?, updated_at = ? WHERE id = ?;",
                params: [.optionalUUID(padFolderId), .date(Date()), .uuid(id)]
            )
        }
    }
}
