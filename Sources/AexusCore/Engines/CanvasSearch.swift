import Foundation

/// Canvas metadata and exact destinations shared by global search and the CLI.
public enum CanvasSearch {
    public struct TopicMatch: Sendable {
        public let topic: MindMapNodeModel
        public let location: String
        public let snippet: String
        public let score: Double

        public func uri(documentID: UUID) -> AexusEntityURI {
            AexusEntityURI(kind: .mindMapNode, entityId: documentID, subId: topic.id.uuidString, title: topic.displayTitle)
        }
    }

    public static func topics(
        in document: MindMapDocument,
        score: (String, String) -> Double?
    ) -> [TopicMatch] {
        // Build the parent lookup only when there is a match that needs context.
        var titlesByID: [UUID: String]?
        return document.nodes.compactMap { topic in
            let details = [topic.noteText, topic.quoteText ?? "", topic.labels.joined(separator: " ")].filter { !$0.isEmpty }
            guard let value = score(topic.displayTitle, details.joined(separator: " ")) else { return nil }
            if titlesByID == nil {
                titlesByID = Dictionary(document.nodes.map { ($0.id, $0.displayTitle) }, uniquingKeysWith: { first, _ in first })
            }
            let parent = topic.parentId.flatMap { titlesByID?[$0] }
            return TopicMatch(
                topic: topic,
                location: [parent, document.title].compactMap { $0 }.joined(separator: " · "),
                snippet: details.first { score("", $0) != nil } ?? details.first ?? "",
                score: value
            )
        }
    }

    public struct DrawioShape: Sendable {
        public let pageId: String
        public let pageName: String
        public let cellId: String
        public let label: String
        public let noteId: UUID?

        public func uri(diagramID: UUID, title: String? = nil) -> AexusEntityURI {
            if pageId.contains(":") {
                return AexusEntityURI(kind: .drawioDiagram, entityId: diagramID, subId: cellId, drawioPageId: pageId, title: title)
            }
            return AexusEntityURI(kind: .drawioDiagram, entityId: diagramID, subId: "\(pageId):\(cellId)", title: title)
        }

        public func match(
            noteTitle: String? = nil,
            noteSnippet: String? = nil,
            score: (String, String) -> Double?
        ) -> (title: String, snippet: String, score: Double)? {
            let details = [noteTitle, noteSnippet].compactMap { $0 }.filter { !$0.isEmpty }
            guard let value = score(label, details.joined(separator: " ")) else { return nil }
            let title = label.isEmpty ? noteTitle ?? "画布节点" : label
            return (title, details.first { $0 != title && score("", $0) != nil } ?? "", value)
        }
    }

    public static func drawioShapes(in diagram: DrawioDiagram) -> [DrawioShape] {
        (try? AexusCanvasDSL.drawioSearchShapes(diagram.xmlContent)) ?? []
    }

    public static func drawioNoteIDsByPage(_ bindings: [DrawioNodeBinding]) -> [String: [String: UUID]] {
        Dictionary(grouping: bindings, by: \.pageId).mapValues { page in
            Dictionary(page.map { ($0.cellId, $0.noteId) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// Held by the App's Draw.io store across queries. Only changed XML needs another metadata pass.
    public final class DrawioIndex: @unchecked Sendable {
        private final class Entry: NSObject {
            let xml: String
            let shapes: [DrawioShape]

            init(xml: String, shapes: [DrawioShape]) {
                self.xml = xml
                self.shapes = shapes
            }
        }
        private let entries = NSCache<NSUUID, Entry>()

        public init() {}

        public func shapes(in diagram: DrawioDiagram) -> [DrawioShape] {
            let key = diagram.id as NSUUID
            if let cached = entries.object(forKey: key), cached.xml == diagram.xmlContent {
                return cached.shapes
            }
            let shapes = CanvasSearch.drawioShapes(in: diagram)
            entries.setObject(Entry(xml: diagram.xmlContent, shapes: shapes), forKey: key)
            return shapes
        }
    }
}
