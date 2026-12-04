import Foundation

public struct BlockWorkspaceBridge {
    public enum TemplateResult {
        case page(BlockPage)
        case database(WorkspaceDatabase)
    }

    private let pages: BlockPageRepository
    private let workspace: WorkspaceRepository
    private let links: CrossLinkRepository

    public init(pages: BlockPageRepository) {
        self.pages = pages
        self.workspace = WorkspaceRepository(database: pages.database)
        self.links = CrossLinkRepository(database: pages.database)
    }

    @discardableResult
    public func syncNote(pageId: UUID, notes: NoteRepository, fallbackFolderId: UUID? = nil) throws -> Note {
        let page = try activePage(pageId)
        let fallback = try fallbackFolderId ?? notes.defaultNotesFolder().id
        let draft = page.toNote(folderId: fallback)
        let stableId = CrossLinkIDCodec.resolveUUID("block-page-note:\(pageId.uuidString)")
        let linked = try page.linkedNoteId.flatMap { try notes.fetchNote(id: $0) }
        let existing = try linked ?? notes.fetchNote(id: stableId)
        let note: Note
        if var current = existing, !current.isDeleted {
            guard !current.isLocked else { throw RepositoryError.lockedNoteRequiresPassword }
            current.document = draft.document
            note = try notes.saveNote(current, duringEditing: true)
        } else {
            note = try notes.createNote(
                inFolder: draft.folderId, title: draft.title, document: draft.document,
                id: existing == nil ? stableId : UUID()
            )
        }
        _ = try pages.updateWorkspacePage(id: pageId) { $0.linkedNoteId = note.id }
        try link(pageId: pageId, kind: .note, id: note.id, relation: .synced)
        try link(pageId: pageId, kind: .note, id: note.id, relation: .reference)
        return note
    }

    @discardableResult
    public func importNote(_ note: Note, parentPageId: UUID? = nil) throws -> BlockPage {
        guard !note.isDeleted else { throw RepositoryError.noteNotFound(note.id) }
        let draft = BlockPage.fromNote(note, parentPageId: parentPageId)
        let page = try pages.createPage(
            title: draft.title, icon: draft.icon, coverStyle: BlockPageCoverPreset.paper.rawValue,
            parentPageId: parentPageId, folderId: draft.folderId, isFavorite: draft.isFavorite,
            blocks: draft.blocks, properties: draft.properties, linkedNoteId: note.id
        )
        try link(pageId: page.id, kind: .note, id: note.id, relation: .derivedFrom)
        return page
    }

    @discardableResult
    public func generateMindMap(pageId: UUID) throws -> MindMapDocument {
        let page = try activePage(pageId)
        let maps = MindMapRepository(database: pages.database)
        let map = try maps.saveDocument(Self.compileToMindMap(page))
        do {
            _ = try pages.updateWorkspacePage(id: pageId) {
                $0.blocks.append(.mindMapEmbed(mindMapId: map.id, title: map.title, summary: "\(map.nodeCount) 个主题节点"))
            }
        } catch {
            try? maps.deleteDocument(id: map.id)
            throw error
        }
        try link(pageId: pageId, kind: .mindMap, id: map.id, relation: .compiledTo)
        try link(pageId: pageId, kind: .mindMap, id: map.id, relation: .reference)
        return map
    }

    @discardableResult
    public func embedDatabase(
        pageId: UUID, title: String = "内嵌任务看板", colorHex: String = "#007AFF"
    ) throws -> WorkspaceDatabase {
        _ = try activePage(pageId)
        let database = try createStructuredDatabase(
            title: title, icon: "rectangle.split.3x1", colorHex: colorHex, parentPageId: pageId
        )
        do {
            _ = try pages.updateWorkspacePage(id: pageId) {
                $0.blocks.append(.inlineDatabase(database.id, title: database.title))
            }
        } catch {
            try? workspace.deleteDatabase(id: database.id)
            throw error
        }
        try link(pageId: pageId, kind: .workspaceDatabase, id: database.id, relation: .reference)
        return database
    }

    public func studyExcerptBlock(excerptId: UUID) throws -> PageBlock? {
        guard let excerpt = try StudyRepository(database: pages.database).fetchExcerpt(id: excerptId) else { return nil }
        return .studyExcerptEmbed(
            excerptId: excerpt.id, documentId: excerpt.documentId, pageIndex: excerpt.pageIndex,
            quote: excerpt.quoteText, comment: excerpt.commentText
        )
    }

    public func embedStudyExcerpt(pageId: UUID, excerptId: UUID) throws -> PageBlock? {
        _ = try activePage(pageId)
        guard let block = try studyExcerptBlock(excerptId: excerptId) else { return nil }
        _ = try pages.updateWorkspacePage(id: pageId) { $0.blocks.append(block) }
        try link(pageId: pageId, kind: .studyExcerpt, id: excerptId, relation: .reference)
        return block
    }

    @discardableResult
    public func createStructuredDatabase(
        title: String, icon: String = "tablecells", colorHex: String = "#007AFF",
        parentPageId: UUID? = nil, seedSampleItems: Bool = true
    ) throws -> WorkspaceDatabase {
        let module = DatabasePropertySchema(
            name: "Module", type: .select, options: [
                PropertyOption(label: "Core Engine", colorHex: "#007AFF"),
                PropertyOption(label: "Native UI", colorHex: "#AF52DE"),
                PropertyOption(label: "QA & Polish", colorHex: "#34C759")
            ], isVisibleInCard: true
        )
        let points = DatabasePropertySchema(name: "Points", type: .number, isVisibleInCard: true)
        let specURL = DatabasePropertySchema(name: "Spec Link", type: .url)
        let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let database = try workspace.saveDatabase(WorkspaceDatabase(
            title: resolvedTitle.isEmpty ? "Untitled Database" : resolvedTitle, icon: icon,
            colorHex: colorHex, properties: [module, points, specURL], defaultViewType: .board
        ), parentPageId: parentPageId)
        let tabs = DatabaseAdvancedConfig.defaultSixViewTabs(defaultType: .board)
        let config = DatabaseAdvancedConfig(
            activeViewTabId: tabs.first?.id, activeViewType: .board, viewTabs: tabs,
            columnSummaries: [
                FilterFieldTarget.title.storageKey: .countAll,
                FilterFieldTarget.isCompleted.storageKey: .checkedPercent,
                FilterFieldTarget.property(points.id).storageKey: .sum
            ], formulas: [
                FormulaPropertySpec(
                    name: "Weighted Score",
                    expression: "if(prop(\"Completed\"), prop(\"Points\") * 10, prop(\"Points\") * 5)",
                    format: .number(decimals: 0), isVisibleInTable: true
                )
            ]
        )
        do {
            try workspace.saveAdvancedConfig(config, forDatabase: database.id)
            if seedSampleItems {
                try seedProjectItems(database: database, module: module, points: points)
            }
        } catch {
            try? workspace.deleteDatabase(id: database.id)
            throw error
        }
        return database
    }

    @discardableResult
    public func applyTemplate(
        _ blueprint: BlockWorkspaceStarterBlueprint, title: String? = nil,
        parentPageId: UUID? = nil, targetPageId: UUID? = nil
    ) throws -> TemplateResult {
        let title = title ?? blueprint.title
        if blueprint.createsStandaloneDatabase && targetPageId == nil {
            return .database(try createStructuredDatabase(title: title, icon: blueprint.icon, colorHex: blueprint.tintHex))
        }

        let blocks = blueprint.previewBlocks.map(BlockTreeEngine.cloneWithFreshIDs)
        let page: BlockPage
        if let targetPageId {
            _ = try activePage(targetPageId)
            let database = try blueprint.embedsInlineDatabase
                ? createStructuredDatabase(title: "\(title) · 任务看板", icon: "rectangle.split.3x1",
                                               colorHex: blueprint.tintHex, parentPageId: targetPageId) : nil
            do {
                page = try pages.updateWorkspacePage(id: targetPageId) { existing in
                    existing.title = title
                    existing.icon = blueprint.icon
                    existing.coverStyle = blueprint.coverPreset.rawValue
                    existing.isFullWidth = blueprint.isFullWidth
                    existing.blocks = blocks
                    existing.properties.merge(blueprint.defaultProperties) { _, replacement in replacement }
                    if let database { existing.blocks.append(.inlineDatabase(database.id, title: database.title)) }
                }
            } catch {
                if let database { try? workspace.deleteDatabase(id: database.id) }
                throw error
            }
            if let database { try link(pageId: page.id, kind: .workspaceDatabase, id: database.id, relation: .reference) }
        } else {
            let created = try pages.createPage(
                title: title, icon: blueprint.icon, coverStyle: blueprint.coverPreset.rawValue,
                parentPageId: parentPageId, isFullWidth: blueprint.isFullWidth,
                blocks: blocks, properties: blueprint.defaultProperties
            )
            if blueprint.embedsInlineDatabase {
                do {
                    _ = try embedDatabase(pageId: created.id, title: "\(title) · 冲刺看板", colorHex: blueprint.tintHex)
                } catch {
                    try? pages.permanentlyDeletePage(id: created.id)
                    throw error
                }
            }
            if let parentPageId {
                _ = try pages.updateWorkspacePage(id: parentPageId) {
                    $0.blocks.append(.subpageLink(created.id, title: created.displayTitle))
                }
            }
            page = try activePage(created.id)
        }
        return .page(page)
    }

    private func activePage(_ id: UUID) throws -> BlockPage {
        guard let page = try pages.fetchPage(id: id), !page.isDeleted else {
            throw BlockPageRepositoryError.pageNotFound(id)
        }
        return page
    }

    private func link(pageId: UUID, kind: CrossLinkEntityKind, id: UUID, relation: CrossLinkRelationType) throws {
        _ = try links.link(sourceKind: .blockPage, sourceId: pageId, targetKind: kind, targetId: id, relation: relation)
    }

    private func seedProjectItems(database: WorkspaceDatabase, module: DatabasePropertySchema, points: DatabasePropertySchema) throws {
        let columns = database.sortedColumns
        let now = Date()
        let samples: [WorkspaceItem] = [
            WorkspaceItem(
                databaseId: database.id, title: "定义领域模型与 SQLite Schema 契约",
                notes: "确保与既有数据 100% 无损兼容。", columnId: columns[2].id, sortOrder: 0,
                isCompleted: true, completedAt: now, dueDate: Calendar.current.date(byAdding: .day, value: -1, to: now),
                priority: .high, tags: ["architecture"],
                propertyValues: [module.id: .select(module.options[0].id), points.id: .number(5)]
            ),
            WorkspaceItem(
                databaseId: database.id, title: "打磨多视图联动与 120Hz 交互动效",
                notes: "支持 Table / Board / Timeline / Calendar / Gallery / List 无缝切换。", columnId: columns[1].id,
                sortOrder: 1, dueDate: Calendar.current.date(byAdding: .day, value: 2, to: now),
                priority: .high, isFlagged: true, tags: ["ux", "macos"],
                propertyValues: [module.id: .select(module.options[1].id), points.id: .number(8)]
            ),
            WorkspaceItem(
                databaseId: database.id, title: "补充端到端回归单测与导出校验",
                notes: "覆盖复合过滤、公式求值与 Markdown 导出。", columnId: columns[0].id,
                sortOrder: 2, dueDate: Calendar.current.date(byAdding: .day, value: 5, to: now),
                priority: .medium, tags: ["testing"],
                propertyValues: [module.id: .select(module.options[2].id), points.id: .number(3)]
            )
        ]
        for item in samples { _ = try workspace.saveItem(item) }
    }
}
