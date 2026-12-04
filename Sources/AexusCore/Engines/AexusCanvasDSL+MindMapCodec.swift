import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - 5. MindMap JSON & Model Bidirectional Codec

    public static func toMindMapDocument(
        _ doc: CanvasDSLDocument,
        existingId: UUID? = nil
    ) -> MindMapDocument {
        let converted = doc.kind == .mindmap ? doc : convert(doc, to: .mindmap)
        let flat = flattenNodesPreservingOrder(converted.nodes)
        let now = Date()

        var uuidByStringId: [String: UUID] = [:]
        for node in flat {
            if let direct = UUID(uuidString: node.id) {
                uuidByStringId[node.id] = direct
            } else {
                uuidByStringId[node.id] = CrossLinkIDCodec.resolveUUID("mindmap-node:\(node.id)")
            }
        }

        let rootDSL = flat.first(where: { $0.parentId == nil && !$0.isFloating }) ?? flat.first
        let rootUUID = rootDSL.flatMap { uuidByStringId[$0.id] } ?? UUID()

        var siblingCounter: [UUID?: Int] = [:]
        var models: [MindMapNodeModel] = flat.map { node in
            let nid = uuidByStringId[node.id] ?? UUID()
            let pid = node.parentId.flatMap { uuidByStringId[$0] }
            let sortIdx = siblingCounter[pid, default: 0]
            siblingCounter[pid, default: 0] += 1

            let floatingPt: MindMapPoint? = node.isFloating
                ? MindMapPoint(x: node.frame?.x ?? 280, y: node.frame?.y ?? -140)
                : nil

            let taskInfo: MindMapNodeTaskInfo? = node.schedule.map { sched in
                let startDate = parseISODate(sched.startDateISO) ?? Calendar.current.startOfDay(for: now)
                let endDate = parseISODate(sched.endDateISO) ?? startDate
                return MindMapNodeTaskInfo(
                    startDate: startDate,
                    endDate: endDate,
                    progress: sched.progress ?? 0,
                    assignee: sched.assignee ?? "",
                    isMilestone: sched.isMilestone
                )
            }

            let resolvedShapeHex: String? = {
                if let shape = node.shape, let mmShape = MindMapNodeShape(rawValue: shape) {
                    return mmShape.rawValue
                }
                return node.shape
            }()

            return MindMapNodeModel(
                id: nid,
                parentId: nid == rootUUID ? nil : pid,
                title: node.title,
                noteText: node.noteText,
                quoteText: node.quoteText,
                sourcePageIndex: node.sourcePageIndex,
                marker: node.marker,
                stickerRaw: node.stickerRaw,
                labels: node.labels,
                shapeHex: resolvedShapeHex,
                colorHex: node.colorHex ?? node.fillHex ?? node.strokeHex,
                hyperlinkURL: node.hyperlinkURL,
                equationLatex: node.equationLatex,
                calloutText: node.calloutText,
                isCollapsed: node.isCollapsed,
                sortOrder: sortIdx,
                preferredSide: node.preferredSide,
                floatingPosition: floatingPt,
                taskInfo: taskInfo,
                linkedNoteId: node.linkedNoteId,
                linkedStudyDocumentId: node.linkedStudyDocumentId,
                linkedStudyExcerptId: node.linkedStudyExcerptId,
                linkedBlockPageId: node.linkedBlockPageId,
                createdAt: now,
                updatedAt: now
            )
        }

        if models.isEmpty {
            models = [
                MindMapNodeModel(
                    id: rootUUID,
                    parentId: nil,
                    title: converted.title,
                    sortOrder: 0,
                    createdAt: now,
                    updatedAt: now
                )
            ]
        }

        let mappedBoundaries: [MindMapBoundary] = converted.boundaries.compactMap { b in
            let rUUID = uuidByStringId[b.rootNodeId] ?? b.nodeIds.first.flatMap { uuidByStringId[$0] }
            guard let rUUID else { return nil }
            let nUUIDs = b.nodeIds.compactMap { uuidByStringId[$0] }
            return MindMapBoundary(
                id: UUID(uuidString: b.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-boundary:\(b.id)"),
                rootNodeId: rUUID,
                nodeIds: nUUIDs.isEmpty ? [rUUID] : nUUIDs,
                title: b.title,
                colorHex: b.colorHex,
                isDashed: b.isDashed
            )
        }

        let mappedSummaries: [MindMapSummary] = converted.summaries.compactMap { s in
            guard let pUUID = uuidByStringId[s.parentNodeId] else { return nil }
            let tUUIDs = s.targetNodeIds.compactMap { uuidByStringId[$0] }
            return MindMapSummary(
                id: UUID(uuidString: s.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-summary:\(s.id)"),
                parentNodeId: pUUID,
                targetNodeIds: tUUIDs,
                title: s.title,
                colorHex: s.colorHex
            )
        }

        let mappedRelationships: [MindMapRelationship] = converted.edges.compactMap { e in
            guard let sUUID = uuidByStringId[e.sourceId],
                  let tUUID = uuidByStringId[e.targetId] else { return nil }
            return MindMapRelationship(
                id: UUID(uuidString: e.id) ?? CrossLinkIDCodec.resolveUUID("mindmap-rel:\(e.id)"),
                sourceNodeId: sUUID,
                targetNodeId: tUUID,
                label: e.label.isEmpty ? "Related" : e.label,
                colorHex: e.colorHex ?? "#F97316",
                bendOffset: MindMapPoint(x: e.bendX ?? 0, y: e.bendY ?? -56),
                isDashed: e.isDashed
            )
        }

        let annotations = MindMapAnnotationsPayload(
            boundaries: mappedBoundaries,
            summaries: mappedSummaries,
            relationships: mappedRelationships,
            lineStyleRaw: converted.lineStyleRaw,
            branchColorModeRaw: converted.branchColorModeRaw,
            numberingStyleRaw: converted.numberingStyleRaw,
            directionRaw: converted.direction.rawValue
        )

        var mmDoc = MindMapDocument(
            id: existingId ?? UUID(),
            title: converted.title,
            structureRaw: converted.structure.rawValue,
            themeId: converted.themeId,
            rootNodeId: rootUUID,
            nodes: models,
            annotations: annotations,
            linkedStudyDocId: converted.linkedStudyDocId,
            linkedNoteId: converted.linkedNoteId,
            createdAt: now,
            updatedAt: now
        )
        mmDoc.normalizeTreeInvariants()
        return mmDoc
    }

    public static func fromMindMapDocument(_ document: MindMapDocument) -> CanvasDSLDocument {
        var docCopy = document
        docCopy.normalizeTreeInvariants()

        // Generate clean readable IDs (or preserve UUIDs safely if needed — use short deterministic IDs when no collisions, or UUIDs? Using clean readable slug/short IDs OR UUIDs? Wait: preserving UUID string or short ID? Let's use UUID strings ONLY when non-unique or keep short `n_<8hex>` / full UUID? Full UUIDs are valid `[A-Za-z0-9_-]` and guarantee 100% lossless round-trip of UUID identity!)
        // Wait: let's check if UUID strings look clean and pass `parse` -> `toMindMapDocument` with exact UUID equality!
        // Yes! Full UUID strings (`node.id.uuidString`) match `UUID(uuidString:)` in `toMindMapDocument`, guaranteeing 100% UUID identity preservation across round-trips!
        func makeDSLNode(from model: MindMapNodeModel) -> CanvasDSLNode {
            let isFloating = model.parentId == nil && model.id != docCopy.rootNodeId
            let frame: CanvasDSLRect? = isFloating
                ? model.floatingPosition.map { CanvasDSLRect(x: $0.x, y: $0.y, width: 160, height: 48) }
                : nil

            let sched: CanvasDSLTaskSchedule? = model.taskInfo.map { info in
                CanvasDSLTaskSchedule(
                    startDateISO: formatISODate(info.startDate),
                    endDateISO: formatISODate(info.endDate),
                    progress: info.progress,
                    assignee: info.assignee.isEmpty ? nil : info.assignee,
                    isMilestone: info.isMilestone
                )
            }

            let kids = docCopy.children(of: model.id).map { makeDSLNode(from: $0) }
            return CanvasDSLNode(
                id: model.id.uuidString,
                parentId: model.parentId?.uuidString,
                title: model.title,
                noteText: model.noteText,
                quoteText: model.quoteText,
                sourcePageIndex: model.sourcePageIndex,
                shape: model.shapeHex,
                colorHex: model.colorHex,
                marker: model.marker,
                stickerRaw: model.stickerRaw,
                labels: model.labels,
                hyperlinkURL: model.hyperlinkURL,
                equationLatex: model.equationLatex,
                calloutText: model.calloutText,
                isCollapsed: model.isCollapsed,
                isFloating: isFloating,
                preferredSide: model.preferredSide,
                schedule: sched,
                frame: frame,
                linkedNoteId: model.linkedNoteId,
                linkedStudyDocumentId: model.linkedStudyDocumentId,
                linkedStudyExcerptId: model.linkedStudyExcerptId,
                linkedBlockPageId: model.linkedBlockPageId,
                children: kids
            )
        }

        var topNodes: [CanvasDSLNode] = []
        if let root = docCopy.rootNode {
            topNodes.append(makeDSLNode(from: root))
        }
        for fl in docCopy.floatingTopics {
            topNodes.append(makeDSLNode(from: fl))
        }

        let boundaries = docCopy.annotations.boundaries.map { b in
            CanvasDSLBoundary(
                id: b.id.uuidString,
                rootNodeId: b.rootNodeId.uuidString,
                nodeIds: b.nodeIds.map(\.uuidString),
                title: b.title,
                colorHex: b.colorHex,
                isDashed: b.isDashed
            )
        }

        let summaries = docCopy.annotations.summaries.map { s in
            CanvasDSLSummary(
                id: s.id.uuidString,
                parentNodeId: s.parentNodeId.uuidString,
                targetNodeIds: s.targetNodeIds.map(\.uuidString),
                title: s.title,
                colorHex: s.colorHex
            )
        }

        let edges = docCopy.annotations.relationships.map { r in
            CanvasDSLEdge(
                id: r.id.uuidString,
                sourceId: r.sourceNodeId.uuidString,
                targetId: r.targetNodeId.uuidString,
                label: r.label,
                colorHex: r.colorHex,
                isDashed: r.isDashed,
                arrow: "open",
                bendX: r.bendOffset.x,
                bendY: r.bendOffset.y
            )
        }

        let direction: CanvasDSLDirection = {
            if let raw = docCopy.annotations.directionRaw,
               let parsed = CanvasDSLDirection(rawValue: raw) {
                return parsed
            }
            switch docCopy.structure {
            case .orgChart: return .TB
            default: return .LR
            }
        }()

        return CanvasDSLDocument(
            version: 1,
            kind: .mindmap,
            title: docCopy.title,
            direction: direction,
            structure: docCopy.structure,
            themeId: docCopy.themeId,
            lineStyleRaw: docCopy.annotations.lineStyleRaw,
            branchColorModeRaw: docCopy.annotations.branchColorModeRaw,
            numberingStyleRaw: docCopy.annotations.numberingStyleRaw,
            nodes: topNodes,
            groups: [],
            edges: edges,
            boundaries: boundaries,
            summaries: summaries,
            pages: [DrawioPageSummary(id: "page-1", name: docCopy.title, index: 0)],
            linkedNoteId: docCopy.linkedNoteId,
            linkedStudyDocId: docCopy.linkedStudyDocId
        )
    }

    public static func toMindMapJSON(_ doc: CanvasDSLDocument) -> Data {
        let model = toMindMapDocument(doc)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(model)) ?? Data("{}".utf8)
    }

    public static func parseMindMapJSON(_ data: Data) throws -> CanvasDSLDocument {
        let decoder = JSONDecoder()
        var lazyISO: ISO8601DateFormatter?
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            if let iso = try? container.decode(String.self) {
                let fmt = lazyISO ?? {
                    let f = ISO8601DateFormatter()
                    lazyISO = f
                    return f
                }()
                if let parsed = fmt.date(from: iso) {
                    return parsed
                }
            }
            return Date()
        }
        let model = try decoder.decode(MindMapDocument.self, from: data)
        return fromMindMapDocument(model)
    }

    public static func fromMindMapJSON(_ data: Data) -> CanvasDSLDocument {
        (try? parseMindMapJSON(data)) ?? CanvasDSLDocument(kind: .mindmap, title: "Untitled Mind Map")
    }

    private static func parseISODate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.date(from: raw)
    }

    private static func formatISODate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }
}
