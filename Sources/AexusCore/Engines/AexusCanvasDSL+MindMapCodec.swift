import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - 5. MindMap JSON & Model Bidirectional Codec

    public static func toMindMapDocument(_ doc: CanvasDSLDocument, existingId: UUID? = nil) -> MindMapDocument {
        let converted = doc.kind == .mindmap ? doc : convert(doc, to: .mindmap)
        let flat = flattenNodesPreservingOrder(converted.nodes)
        let now = Date()
        let uuidByStringId = Dictionary(
            flat.map { ($0.id, UUID(uuidString: $0.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-node:\($0.id)")) },
            uniquingKeysWith: { _, last in last }
        )

        let rootDSL = flat.first(where: { $0.parentId == nil && !$0.isFloating }) ?? flat.first
        let rootUUID = rootDSL.flatMap { uuidByStringId[$0.id] } ?? UUID()

        var siblingCounter: [UUID?: Int] = [:]
        var models: [MindMapNodeModel] = flat.map { node in
            let nid = uuidByStringId[node.id] ?? UUID()
            let pid = node.parentId.flatMap { uuidByStringId[$0] }
            let sortIdx = siblingCounter[pid, default: 0]
            siblingCounter[pid, default: 0] += 1

            let floatingPt = node.isFloating ? MindMapPoint(x: node.frame?.x ?? 280, y: node.frame?.y ?? -140) : nil
            let taskInfo = node.schedule.map { sched -> MindMapNodeTaskInfo in
                let startDate = parseISODate(sched.startDateISO) ?? Calendar.current.startOfDay(for: now)
                return MindMapNodeTaskInfo(
                    startDate: startDate,
                    endDate: parseISODate(sched.endDateISO) ?? startDate,
                    progress: sched.progress ?? 0,
                    assignee: sched.assignee ?? "",
                    isMilestone: sched.isMilestone
                )
            }

            return MindMapNodeModel(
                id: nid, parentId: nid == rootUUID ? nil : pid, title: node.title,
                noteText: node.noteText, quoteText: node.quoteText, sourcePageIndex: node.sourcePageIndex,
                marker: node.marker, stickerRaw: node.stickerRaw, labels: node.labels,
                shapeHex: node.shape, colorHex: node.colorHex ?? node.fillHex ?? node.strokeHex,
                hyperlinkURL: node.hyperlinkURL, equationLatex: node.equationLatex, calloutText: node.calloutText,
                isCollapsed: node.isCollapsed, sortOrder: sortIdx, preferredSide: node.preferredSide,
                floatingPosition: floatingPt, taskInfo: taskInfo,
                linkedNoteId: node.linkedNoteId, linkedStudyDocumentId: node.linkedStudyDocumentId,
                linkedStudyExcerptId: node.linkedStudyExcerptId, linkedBlockPageId: node.linkedBlockPageId,
                createdAt: now, updatedAt: now
            )
        }

        if models.isEmpty {
            models = [MindMapNodeModel(id: rootUUID, parentId: nil, title: converted.title, sortOrder: 0, createdAt: now, updatedAt: now)]
        }

        let mappedBoundaries: [MindMapBoundary] = converted.boundaries.compactMap { b in
            guard let rUUID = uuidByStringId[b.rootNodeId] ?? b.nodeIds.first.flatMap({ uuidByStringId[$0] }) else { return nil }
            let nUUIDs = b.nodeIds.compactMap { uuidByStringId[$0] }
            return MindMapBoundary(
                id: UUID(uuidString: b.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-boundary:\(b.id)"),
                rootNodeId: rUUID, nodeIds: nUUIDs.isEmpty ? [rUUID] : nUUIDs,
                title: b.title, colorHex: b.colorHex, isDashed: b.isDashed
            )
        }

        let mappedSummaries: [MindMapSummary] = converted.summaries.compactMap { s in
            guard let pUUID = uuidByStringId[s.parentNodeId] else { return nil }
            return MindMapSummary(
                id: UUID(uuidString: s.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-summary:\(s.id)"),
                parentNodeId: pUUID, targetNodeIds: s.targetNodeIds.compactMap { uuidByStringId[$0] },
                title: s.title, colorHex: s.colorHex
            )
        }

        let mappedRelationships: [MindMapRelationship] = converted.edges.compactMap { e in
            guard let sUUID = uuidByStringId[e.sourceId], let tUUID = uuidByStringId[e.targetId] else { return nil }
            return MindMapRelationship(
                id: UUID(uuidString: e.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-rel:\(e.id)"),
                sourceNodeId: sUUID, targetNodeId: tUUID,
                label: e.label.isEmpty ? "Related" : e.label, colorHex: e.colorHex ?? "#F97316",
                bendOffset: MindMapPoint(x: e.bendX ?? 0, y: e.bendY ?? -56), isDashed: e.isDashed
            )
        }

        let annotations = MindMapAnnotationsPayload(
            boundaries: mappedBoundaries, summaries: mappedSummaries, relationships: mappedRelationships,
            lineStyleRaw: converted.lineStyleRaw, branchColorModeRaw: converted.branchColorModeRaw,
            numberingStyleRaw: converted.numberingStyleRaw, directionRaw: converted.direction.rawValue
        )

        var mmDoc = MindMapDocument(
            id: existingId ?? UUID(), title: converted.title, structureRaw: converted.structure.rawValue,
            themeId: converted.themeId, rootNodeId: rootUUID, nodes: models, annotations: annotations,
            linkedStudyDocId: converted.linkedStudyDocId, linkedNoteId: converted.linkedNoteId,
            createdAt: now, updatedAt: now
        )
        mmDoc.normalizeTreeInvariants()
        return mmDoc
    }

    public static func fromMindMapDocument(_ document: MindMapDocument) -> CanvasDSLDocument {
        var docCopy = document
        docCopy.normalizeTreeInvariants()

        func makeDSLNode(from model: MindMapNodeModel) -> CanvasDSLNode {
            let isFloating = model.parentId == nil && model.id != docCopy.rootNodeId
            let frame = isFloating ? model.floatingPosition.map { CanvasDSLRect(x: $0.x, y: $0.y, width: 160, height: 48) } : nil
            let sched = model.taskInfo.map {
                CanvasDSLTaskSchedule(
                    startDateISO: formatISODate($0.startDate), endDateISO: formatISODate($0.endDate),
                    progress: $0.progress, assignee: $0.assignee.isEmpty ? nil : $0.assignee, isMilestone: $0.isMilestone
                )
            }
            return CanvasDSLNode(
                id: model.id.uuidString, parentId: model.parentId?.uuidString, title: model.title,
                noteText: model.noteText, quoteText: model.quoteText, sourcePageIndex: model.sourcePageIndex,
                shape: model.shapeHex, colorHex: model.colorHex, marker: model.marker,
                stickerRaw: model.stickerRaw, labels: model.labels, hyperlinkURL: model.hyperlinkURL,
                equationLatex: model.equationLatex, calloutText: model.calloutText, isCollapsed: model.isCollapsed,
                isFloating: isFloating, preferredSide: model.preferredSide, schedule: sched, frame: frame,
                linkedNoteId: model.linkedNoteId, linkedStudyDocumentId: model.linkedStudyDocumentId,
                linkedStudyExcerptId: model.linkedStudyExcerptId, linkedBlockPageId: model.linkedBlockPageId,
                children: docCopy.children(of: model.id).map(makeDSLNode(from:))
            )
        }

        let topNodes = ((docCopy.rootNode.map { [$0] } ?? []) + docCopy.floatingTopics).map(makeDSLNode(from:))
        let boundaries = docCopy.annotations.boundaries.map {
            CanvasDSLBoundary(
                id: $0.id.uuidString, rootNodeId: $0.rootNodeId.uuidString, nodeIds: $0.nodeIds.map(\.uuidString),
                title: $0.title, colorHex: $0.colorHex, isDashed: $0.isDashed
            )
        }
        let summaries = docCopy.annotations.summaries.map {
            CanvasDSLSummary(
                id: $0.id.uuidString, parentNodeId: $0.parentNodeId.uuidString, targetNodeIds: $0.targetNodeIds.map(\.uuidString),
                title: $0.title, colorHex: $0.colorHex
            )
        }
        let edges = docCopy.annotations.relationships.map {
            CanvasDSLEdge(
                id: $0.id.uuidString, sourceId: $0.sourceNodeId.uuidString, targetId: $0.targetNodeId.uuidString,
                label: $0.label, colorHex: $0.colorHex, isDashed: $0.isDashed, arrow: "open",
                bendX: $0.bendOffset.x, bendY: $0.bendOffset.y
            )
        }
        let direction = docCopy.annotations.directionRaw.flatMap(CanvasDSLDirection.init(rawValue:))
            ?? (docCopy.structure == .orgChart ? .TB : .LR)

        return CanvasDSLDocument(
            version: 1, kind: .mindmap, title: docCopy.title, direction: direction,
            structure: docCopy.structure, themeId: docCopy.themeId,
            lineStyleRaw: docCopy.annotations.lineStyleRaw, branchColorModeRaw: docCopy.annotations.branchColorModeRaw,
            numberingStyleRaw: docCopy.annotations.numberingStyleRaw,
            nodes: topNodes, groups: [], edges: edges, boundaries: boundaries, summaries: summaries,
            pages: [DrawioPageSummary(id: "page-1", name: docCopy.title, index: 0)],
            linkedNoteId: docCopy.linkedNoteId, linkedStudyDocId: docCopy.linkedStudyDocId
        )
    }

    public static func toMindMapJSON(_ doc: CanvasDSLDocument) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(toMindMapDocument(doc))) ?? Data("{}".utf8)
    }

    public static func parseMindMapJSON(_ data: Data) throws -> CanvasDSLDocument {
        let decoder = JSONDecoder()
        var lazyISO: ISO8601DateFormatter?
        decoder.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            if let seconds = try? c.decode(Double.self) { return Date(timeIntervalSince1970: seconds) }
            if let iso = try? c.decode(String.self) {
                let fmt = lazyISO ?? { let f = ISO8601DateFormatter(); lazyISO = f; return f }()
                if let parsed = fmt.date(from: iso) { return parsed }
            }
            return Date()
        }
        return fromMindMapDocument(try decoder.decode(MindMapDocument.self, from: data))
    }

    private static var isoDayFormatter: DateFormatter {
        let key = "AexusCanvasDSL.isoDayFormatter"
        if let cached = Thread.current.threadDictionary[key] as? DateFormatter { return cached }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        Thread.current.threadDictionary[key] = df
        return df
    }

    private static func parseISODate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return isoDayFormatter.date(from: raw)
    }

    private static func formatISODate(_ date: Date) -> String {
        isoDayFormatter.string(from: date)
    }
}
