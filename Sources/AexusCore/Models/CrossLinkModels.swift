import Foundation

// MARK: - Cross-Module Entity Kinds & Relation Types

/// Canonical domain entity kinds participating in Aexus-Notes bidirectional cross-space linking
/// (`Note <-> Study Studio <-> Block Workspace <-> MindMap Studio <-> Structured Database <-> Draw.io`).
public enum CrossLinkEntityKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case note = "note"
    case studyDocument = "studyDocument"
    case studyExcerpt = "studyExcerpt"
    case studyFlashcard = "studyFlashcard"
    case blockPage = "blockPage"
    case workspaceDatabase = "workspaceDatabase"
    case workspaceItem = "workspaceItem"
    case mindMap = "mindMap"
    case mindMapNode = "mindMapNode"
    case drawioDiagram = "drawioDiagram"

    public var id: String { rawValue }

    // Convenience static aliases for ergonomic call sites across modules
    public static let study: CrossLinkEntityKind = .studyDocument
    public static let excerpt: CrossLinkEntityKind = .studyExcerpt
    public static let flashcard: CrossLinkEntityKind = .studyFlashcard
    public static let page: CrossLinkEntityKind = .blockPage
    public static let database: CrossLinkEntityKind = .workspaceDatabase
    public static let mindmap: CrossLinkEntityKind = .mindMap
    public static let drawio: CrossLinkEntityKind = .drawioDiagram

    public var displayName: String {
        switch self {
        case .note: return L10n.t("笔记", "Note")
        case .studyDocument: return L10n.t("阅读文献", "Reader Document")
        case .studyExcerpt: return L10n.t("阅读摘录", "Study Excerpt")
        case .studyFlashcard: return L10n.t("闪卡", "Flashcard")
        case .blockPage: return L10n.t("工作区页面", "Workspace Page")
        case .workspaceDatabase: return L10n.t("数据库", "Database")
        case .workspaceItem: return L10n.t("数据库条目", "Database Item")
        case .mindMap: return L10n.t("思维导图", "Mind Map")
        case .mindMapNode: return L10n.t("导图主题", "Mind Map Topic")
        case .drawioDiagram: return L10n.t("节点流图", "Node Flow")
        }
    }

    public var systemImage: String {
        switch self {
        case .note: return "doc.text"
        case .studyDocument: return "book.pages"
        case .studyExcerpt: return "highlighter"
        case .studyFlashcard: return "rectangle.on.rectangle.angled"
        case .blockPage: return "doc.richtext"
        case .workspaceDatabase: return "tablecells"
        case .workspaceItem: return "checklist"
        case .mindMap: return "arrow.triangle.branch"
        case .mindMapNode: return "capsule.portrait"
        case .drawioDiagram: return "flowchart"
        }
    }

    /// Parses canonical raw values as well as snake_case / shorthand aliases without throwing.
    public static func parse(_ raw: String) -> CrossLinkEntityKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = CrossLinkEntityKind(rawValue: trimmed) {
            return exact
        }
        switch trimmed.lowercased() {
        case "note", "notes":
            return .note
        case "study", "studydocument", "study_document", "studydoc", "study_doc", "reader":
            return .studyDocument
        case "excerpt", "studyexcerpt", "study_excerpt":
            return .studyExcerpt
        case "flashcard", "studyflashcard", "study_flashcard":
            return .studyFlashcard
        case "page", "blockpage", "block_page", "workspace", "mission":
            return .blockPage
        case "database", "workspacedatabase", "workspace_database":
            return .workspaceDatabase
        case "item", "workspaceitem", "workspace_item":
            return .workspaceItem
        case "mindmap", "mind_map", "xmind":
            return .mindMap
        case "mindmapnode", "mind_map_node", "topic":
            return .mindMapNode
        case "drawio", "drawiodiagram", "drawio_diagram", "diagram":
            return .drawioDiagram
        default:
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let parsed = Self.parse(raw) {
            self = parsed
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown CrossLinkEntityKind raw value: \(raw)"
            )
        }
    }
}

/// Semantic edge classification for cross-module links.
public enum CrossLinkRelationType: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case reference = "reference"
    case derivedFrom = "derivedFrom"
    case excerptSource = "excerptSource"
    case embed = "embed"
    case synced = "synced"
    case compiledTo = "compiledTo"
    case taskSync = "taskSync"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .reference: return "Reference"
        case .derivedFrom: return "Derived From"
        case .excerptSource: return "Excerpt Source"
        case .embed: return "Embedded Block"
        case .synced: return "Synced"
        case .compiledTo: return "Compiled To"
        case .taskSync: return "Task Sync"
        }
    }
}

// MARK: - Deterministic UUID Codec for Non-UUID String Identifiers

/// Ensures lossless UUID representation while deterministically mapping arbitrary string IDs if ever supplied.
public enum CrossLinkIDCodec {
    public static func resolveUUID(_ raw: String) -> UUID {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = UUID(uuidString: trimmed) {
            return parsed
        }
        // Deterministic 128-bit FNV-1a dual-lane hash formatted as RFC 4122 v5-compatible UUID
        var hi: UInt64 = 0xcbf29ce484222325
        var lo: UInt64 = 0x84222325cbf29ce4
        for byte in trimmed.utf8 {
            hi ^= UInt64(byte)
            hi &*= 0x100000001b3
            lo ^= UInt64(byte ^ 0x5a)
            lo &*= 0x100000001b3
        }
        var bytes: uuid_t = (
            UInt8((hi >> 56) & 0xff), UInt8((hi >> 48) & 0xff),
            UInt8((hi >> 40) & 0xff), UInt8((hi >> 32) & 0xff),
            UInt8((hi >> 24) & 0xff), UInt8((hi >> 16) & 0xff),
            UInt8(((hi >> 8) & 0x0f) | 0x50), UInt8(hi & 0xff),
            UInt8(((lo >> 56) & 0x3f) | 0x80), UInt8((lo >> 48) & 0xff),
            UInt8((lo >> 40) & 0xff), UInt8((lo >> 32) & 0xff),
            UInt8((lo >> 24) & 0xff), UInt8((lo >> 16) & 0xff),
            UInt8((lo >> 8) & 0xff), UInt8(lo & 0xff)
        )
        return withUnsafePointer(to: &bytes) { ptr in
            UUID(uuid: ptr.pointee)
        }
    }

    public static func cleanSubId(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Cross-Link Endpoint & Persisted Edge Model

/// Addressable endpoint in any Aexus workspace domain, with optional fine-grained anchor (`paragraphId`, `blockId`, `nodeId`, `page:N`).
public struct CrossLinkEndpoint: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var kind: CrossLinkEntityKind
    public var entityId: UUID
    public var subId: String?

    public var id: String {
        if let subId, !subId.isEmpty {
            return "\(kind.rawValue):\(entityId.uuidString):\(subId)"
        }
        return "\(kind.rawValue):\(entityId.uuidString)"
    }

    public init(kind: CrossLinkEntityKind, id: UUID, subId: String? = nil) {
        self.kind = kind
        self.entityId = id
        self.subId = CrossLinkIDCodec.cleanSubId(subId)
    }

    public init(kind: CrossLinkEntityKind, rawId: String, subId: String? = nil) {
        self.kind = kind
        self.entityId = CrossLinkIDCodec.resolveUUID(rawId)
        self.subId = CrossLinkIDCodec.cleanSubId(subId)
    }
}

/// Persisted cross-module directed relation stored in SQLite `entity_cross_links` (Schema v6).
public struct EntityCrossLink: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var sourceKind: CrossLinkEntityKind
    public var sourceId: UUID
    public var sourceSubId: String?
    public var targetKind: CrossLinkEntityKind
    public var targetId: UUID
    public var targetSubId: String?
    public var relationType: String
    public var createdAt: Date

    public var relation: CrossLinkRelationType {
        get { CrossLinkRelationType(rawValue: relationType) ?? .reference }
        set { relationType = newValue.rawValue }
    }

    public var sourceEndpoint: CrossLinkEndpoint {
        CrossLinkEndpoint(kind: sourceKind, id: sourceId, subId: sourceSubId)
    }

    public var targetEndpoint: CrossLinkEndpoint {
        CrossLinkEndpoint(kind: targetKind, id: targetId, subId: targetSubId)
    }

    public init(
        id: UUID = UUID(),
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relationType: String = CrossLinkRelationType.reference.rawValue,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.sourceId = sourceId
        self.sourceSubId = CrossLinkIDCodec.cleanSubId(sourceSubId)
        self.targetKind = targetKind
        self.targetId = targetId
        self.targetSubId = CrossLinkIDCodec.cleanSubId(targetSubId)
        let cleanRel = relationType.trimmingCharacters(in: .whitespacesAndNewlines)
        self.relationType = cleanRel.isEmpty ? CrossLinkRelationType.reference.rawValue : cleanRel
        self.createdAt = createdAt
    }

    public init(
        id: UUID = UUID(),
        sourceKind: CrossLinkEntityKind,
        sourceId: UUID,
        sourceSubId: String? = nil,
        targetKind: CrossLinkEntityKind,
        targetId: UUID,
        targetSubId: String? = nil,
        relation: CrossLinkRelationType,
        createdAt: Date = Date()
    ) {
        self.init(
            id: id,
            sourceKind: sourceKind,
            sourceId: sourceId,
            sourceSubId: sourceSubId,
            targetKind: targetKind,
            targetId: targetId,
            targetSubId: targetSubId,
            relationType: relation.rawValue,
            createdAt: createdAt
        )
    }

    public init(
        id: UUID = UUID(),
        source: CrossLinkEndpoint,
        target: CrossLinkEndpoint,
        relation: CrossLinkRelationType = .reference,
        createdAt: Date = Date()
    ) {
        self.init(
            id: id,
            sourceKind: source.kind,
            sourceId: source.entityId,
            sourceSubId: source.subId,
            targetKind: target.kind,
            targetId: target.entityId,
            targetSubId: target.subId,
            relationType: relation.rawValue,
            createdAt: createdAt
        )
    }

    /// Returns the opposite endpoint when `(kind, entityId)` matches one side of this link, or `nil` otherwise.
    public func counterpart(for kind: CrossLinkEntityKind, id entityId: UUID) -> CrossLinkEndpoint? {
        if sourceKind == kind && sourceId == entityId {
            return targetEndpoint
        }
        if targetKind == kind && targetId == entityId {
            return sourceEndpoint
        }
        return nil
    }

    /// Indicates whether `(kind, entityId)` is the source or target of this link.
    public func involves(kind: CrossLinkEntityKind, id entityId: UUID, subId: String? = nil) -> Bool {
        let cleanSub = CrossLinkIDCodec.cleanSubId(subId)
        let matchesSource = sourceKind == kind && sourceId == entityId && (cleanSub == nil || sourceSubId == cleanSub)
        let matchesTarget = targetKind == kind && targetId == entityId && (cleanSub == nil || targetSubId == cleanSub)
        return matchesSource || matchesTarget
    }
}

/// Direction of a resolved backlink relative to the queried entity.
public enum CrossLinkDirection: String, Codable, Hashable, Sendable {
    case outgoing
    case incoming
}

/// Enriched, privacy-safe summary of a counterpart entity for rendering Provenance Pills & Inspector backlinks.
public struct ResolvedCrossLinkSummary: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID { link.id }
    public let link: EntityCrossLink
    public let direction: CrossLinkDirection
    public let counterpart: CrossLinkEndpoint
    public let title: String
    public let subtitle: String
    public let iconName: String
    public let isRedactedLocked: Bool

    public init(
        link: EntityCrossLink,
        direction: CrossLinkDirection,
        counterpart: CrossLinkEndpoint,
        title: String,
        subtitle: String = "",
        iconName: String? = nil,
        isRedactedLocked: Bool = false
    ) {
        self.link = link
        self.direction = direction
        self.counterpart = counterpart
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName ?? counterpart.kind.systemImage
        self.isRedactedLocked = isRedactedLocked
    }
}

// MARK: - Unified `aexus://` Deep-Link URI Protocol

/// Zero-dependency parser and formatter for `aexus://<domain>/<entityId>?sub=<subId>&page=<N>&title=<...>` deep links
/// (modeled after Aexus-Bot's `hub-entity.ts` cross-view continuity protocol).
public struct AexusEntityURI: Equatable, Hashable, Sendable {
    public static let scheme = "aexus"

    public var kind: CrossLinkEntityKind
    public var entityId: UUID
    public var subId: String?
    public var pageIndex: Int?
    public let drawioPageId: String?
    public var title: String?

    public init(
        kind: CrossLinkEntityKind,
        entityId: UUID,
        subId: String? = nil,
        pageIndex: Int? = nil,
        drawioPageId: String? = nil,
        title: String? = nil
    ) {
        self.kind = kind
        self.entityId = entityId
        self.drawioPageId = kind == .drawioDiagram && drawioPageId?.isEmpty == false ? drawioPageId : nil
        self.subId = self.drawioPageId != nil ? subId.flatMap { $0.isEmpty ? nil : $0 } : CrossLinkIDCodec.cleanSubId(subId)
        self.pageIndex = pageIndex.flatMap { $0 >= 0 ? $0 : nil }
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = (cleanTitle?.isEmpty == false) ? cleanTitle : nil
    }

    public var endpoint: CrossLinkEndpoint {
        let anchor = drawioPageId.flatMap { page in subId.map { "\(page):\($0)" } } ?? subId
        return CrossLinkEndpoint(kind: kind, id: entityId, subId: anchor)
    }

    public var urlString: String {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = kind.rawValue
        components.path = "/\(entityId.uuidString)"

        var queryItems: [URLQueryItem] = []
        if let subId {
            queryItems.append(URLQueryItem(name: "sub", value: subId))
        }
        if let pageIndex {
            queryItems.append(URLQueryItem(name: "page", value: String(pageIndex)))
        }
        if let drawioPageId {
            queryItems.append(URLQueryItem(name: "pageId", value: drawioPageId))
        }
        if let title {
            queryItems.append(URLQueryItem(name: "title", value: String(title.prefix(180))))
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        return components.url?.absoluteString ?? "\(Self.scheme)://\(kind.rawValue)/\(entityId.uuidString)"
    }

    public var url: URL? {
        URL(string: urlString)
    }

    public static func parse(_ raw: String) -> AexusEntityURI? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == scheme,
              let host = components.host,
              let kind = CrossLinkEntityKind.parse(host) else {
            return nil
        }

        let rawPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawPath.isEmpty else { return nil }
        let firstSegment = rawPath.split(separator: "/").first.map(String.init) ?? rawPath
        guard let uuid = UUID(uuidString: firstSegment) else { return nil }

        let items = components.queryItems ?? []
        let sub = items.first(where: { ["sub", "block", "node", "excerpt", "paragraph", "cell"].contains($0.name.lowercased()) })?.value
            ?? components.fragment
        let page = items.first(where: { $0.name.lowercased() == "page" })?.value.flatMap(Int.init)
        let drawioPage = items.first(where: { $0.name.lowercased() == "pageid" })?.value
        let title = items.first(where: { $0.name.lowercased() == "title" })?.value

        return AexusEntityURI(
            kind: kind,
            entityId: uuid,
            subId: sub,
            pageIndex: page,
            drawioPageId: drawioPage,
            title: title
        )
    }
}
