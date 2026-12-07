import Foundation

// MARK: - Topology Map Folder

/// Dedicated VS Code-style folder in the Map sidebar, completely independent from Notes folders.
public struct TopologyFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var parentId: UUID?
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        parentId: UUID? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.parentId = parentId
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Node Note Binding (4-mode: Unbound, Existing/New Notes-page Note, or Decoupled Map-Owned Note)

/// Describes how a node in a Topology Map is bound to a note:
/// - `.none`: Pure node with no note attached.
/// - `.linkedNote(noteId:)`: Bound to a Note managed in the Notes page (either existing or newly created there).
/// - `.detachedMapNote(mapNoteId:)`: Bound to a standalone, Map-owned Note completely decoupled from the Notes page.
public enum TopologyNodeNoteBinding: Codable, Equatable, Hashable, Sendable {
    case none
    case linkedNote(noteId: UUID)
    case detachedMapNote(mapNoteId: UUID)

    private enum CodingKeys: String, CodingKey {
        case kind
        case noteId
        case mapNoteId
    }

    private enum Kind: String, Codable {
        case none
        case linkedNote
        case detachedMapNote
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .none
        switch kind {
        case .none:
            self = .none
        case .linkedNote:
            let id = try container.decode(UUID.self, forKey: .noteId)
            self = .linkedNote(noteId: id)
        case .detachedMapNote:
            let id = try container.decode(UUID.self, forKey: .mapNoteId)
            self = .detachedMapNote(mapNoteId: id)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(Kind.none, forKey: .kind)
        case .linkedNote(let noteId):
            try container.encode(Kind.linkedNote, forKey: .kind)
            try container.encode(noteId, forKey: .noteId)
        case .detachedMapNote(let mapNoteId):
            try container.encode(Kind.detachedMapNote, forKey: .kind)
            try container.encode(mapNoteId, forKey: .mapNoteId)
        }
    }

    public var isBound: Bool {
        if case .none = self { return false }
        return true
    }

    public var linkedNoteId: UUID? {
        if case .linkedNote(let id) = self { return id }
        return nil
    }

    public var detachedMapNoteId: UUID? {
        if case .detachedMapNote(let id) = self { return id }
        return nil
    }
}

// MARK: - Topology Node & Edge

/// A single interactive node on a Topology Map canvas.
public struct TopologyNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    /// Stable short identifier used for clean topology code export & round-trip (e.g. "n1", "gateway").
    public var code: String
    public var title: String
    public var x: Double
    public var y: Double
    public var colorHex: String?
    public var noteBinding: TopologyNodeNoteBinding

    public init(
        id: UUID = UUID(),
        code: String,
        title: String,
        x: Double = 0,
        y: Double = 0,
        colorHex: String? = nil,
        noteBinding: TopologyNodeNoteBinding = .none
    ) {
        self.id = id
        self.code = code
        self.title = title
        self.x = x
        self.y = y
        self.colorHex = colorHex
        self.noteBinding = noteBinding
    }
}

public enum TopologyEdgeStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case solid
    case dashed
}

public enum TopologyEdgeArrowStyle: String, Codable, CaseIterable, Hashable, Sendable {
    case directed
    case bidirectional
    case undirected
}

/// Connection between two nodes in a Topology Map.
public struct TopologyEdge: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var sourceNodeId: UUID
    public var targetNodeId: UUID
    public var label: String
    public var style: TopologyEdgeStyle
    public var arrowStyle: TopologyEdgeArrowStyle
    public var colorHex: String?

    public init(
        id: UUID = UUID(),
        sourceNodeId: UUID,
        targetNodeId: UUID,
        label: String = "",
        style: TopologyEdgeStyle = .solid,
        arrowStyle: TopologyEdgeArrowStyle = .directed,
        colorHex: String? = nil
    ) {
        self.id = id
        self.sourceNodeId = sourceNodeId
        self.targetNodeId = targetNodeId
        self.label = label
        self.style = style
        self.arrowStyle = arrowStyle
        self.colorHex = colorHex
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceNodeId, targetNodeId, label, style, arrowStyle, colorHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.sourceNodeId = try c.decode(UUID.self, forKey: .sourceNodeId)
        self.targetNodeId = try c.decode(UUID.self, forKey: .targetNodeId)
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.style = try c.decodeIfPresent(TopologyEdgeStyle.self, forKey: .style) ?? .solid
        self.arrowStyle = try c.decodeIfPresent(TopologyEdgeArrowStyle.self, forKey: .arrowStyle) ?? .directed
        self.colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
    }
}

// MARK: - Topology Map Document (a "Map" file in the Map sidebar)

/// A standalone Map file persisted in SQLite, holding its own nodes, directed edges, and optional folder membership.
public struct TopologyMapDocument: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var folderId: UUID?
    public var nodes: [TopologyNode]
    public var edges: [TopologyEdge]
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        folderId: UUID? = nil,
        nodes: [TopologyNode] = [],
        edges: [TopologyEdge] = [],
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.folderId = folderId
        self.nodes = nodes
        self.edges = edges
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func nextAvailableNodeCode() -> String {
        let used = Set(nodes.map { $0.code.lowercased() })
        var index = max(1, nodes.count + 1)
        while used.contains("n\(index)") {
            index += 1
        }
        return "n\(index)"
    }
}

// MARK: - Decoupled Map-Owned Note

/// A rich `NoteDocument` owned exclusively by a Map node, stored in `topology_detached_notes`
/// and completely decoupled from the Notes page (`notes` table).
public struct TopologyDetachedNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var mapId: UUID
    public var title: String
    public var document: NoteDocument
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        mapId: UUID,
        title: String,
        document: NoteDocument = NoteDocument.fromPlainText(""),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.mapId = mapId
        self.title = title
        self.document = document
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
