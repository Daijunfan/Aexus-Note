import Foundation
import AexusCore

// MARK: - Aggregated Workspace Todo Item (Home Command Deck)

/// Cross-page checklist item aggregated for the Notion Home Command Deck (`Pending / Done / All`).
public struct BlockWorkspaceTodoItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(pageId.uuidString):\(blockId.uuidString)" }
    public let pageId: UUID
    public let pageTitle: String
    public let pageIcon: String
    public let blockId: UUID
    public let text: String
    public let isChecked: Bool
    public let updatedAt: Date

    public init(
        pageId: UUID,
        pageTitle: String,
        pageIcon: String,
        blockId: UUID,
        text: String,
        isChecked: Bool,
        updatedAt: Date
    ) {
        self.pageId = pageId
        self.pageTitle = pageTitle
        self.pageIcon = pageIcon
        self.blockId = blockId
        self.text = text
        self.isChecked = isChecked
        self.updatedAt = updatedAt
    }
}

// MARK: - Cross-Module Bridge (`Note <-> BlockPage <-> Markdown <-> MindMap`)

public enum BlockWorkspaceNoteBridge {
    // MARK: 1. Workspace Todo Extraction & Toggle

    /// Extracts all non-empty `.todo` blocks across active user pages, sorted with pending tasks first then newest `updatedAt`.
    public static func extractWorkspaceTodos(from pages: [BlockPage]) -> [BlockWorkspaceTodoItem] {
        var output: [BlockWorkspaceTodoItem] = []
        for page in pages where !page.isDeleted && !page.isTemplate && !page.isSyncedSource {
            let flattened = BlockTreeEngine.flattenBlocks(page.blocks)
            for entry in flattened where entry.block.type == .todo {
                let text = entry.block.ownPlainText
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                output.append(
                    BlockWorkspaceTodoItem(
                        pageId: page.id,
                        pageTitle: page.localizedDisplayTitle,
                        pageIcon: page.icon,
                        blockId: entry.block.id,
                        text: text,
                        isChecked: entry.block.isChecked,
                        updatedAt: page.updatedAt
                    )
                )
            }
        }
        return output.sorted { lhs, rhs in
            if lhs.isChecked != rhs.isChecked {
                return !lhs.isChecked && rhs.isChecked
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id < rhs.id
        }
    }

    /// Toggles `isChecked` on a specific `.todo` block inside `blocks`.
    public static func toggleTodoBlock(blockId: UUID, in blocks: [PageBlock]) -> [PageBlock] {
        BlockTreeEngine.updateBlock(id: blockId, in: blocks) { block in
            if block.type == .todo {
                block.isChecked.toggle()
            }
        }
    }

    // MARK: 2. Rich Markdown Export (Including Inline Structured Databases)

    /// Exports a `BlockPage` to clean GitHub-Flavored Markdown, expanding any `.inlineDatabase` into a Markdown table.
    public static func exportRichMarkdown(
        page: BlockPage,
        databasesById: [UUID: WorkspaceDatabase] = [:],
        itemsByDatabaseId: [UUID: [WorkspaceItem]] = [:]
    ) -> String {
        var lines: [String] = ["# \(page.localizedDisplayTitle)", ""]
        let visibleProps = page.userVisibleProperties.filter { !$0.value.isEmpty }
        if !visibleProps.isEmpty {
            for (k, v) in visibleProps {
                lines.append("- **\(k)**: \(v)")
            }
            lines.append("")
        }

        func render(_ list: [PageBlock], indent: Int) {
            let pad = String(repeating: "  ", count: max(0, indent))
            var numberedIndex = 0
            for block in list {
                if block.type == .numberedList {
                    numberedIndex += 1
                } else {
                    numberedIndex = 0
                }
                let text = block.ownPlainText
                switch block.type {
                case .paragraph:
                    lines.append(text.isEmpty ? "" : "\(pad)\(text)")
                case .heading1:
                    lines.append("\(pad)# \(text)")
                case .heading2:
                    lines.append("\(pad)## \(text)")
                case .heading3:
                    lines.append("\(pad)### \(text)")
                case .todo:
                    lines.append("\(pad)- [\(block.isChecked ? "x" : " ")] \(text)")
                case .bulletList:
                    lines.append("\(pad)- \(text)")
                case .numberedList:
                    lines.append("\(pad)\(numberedIndex). \(text)")
                case .toggle:
                    lines.append("\(pad)- **\(text.isEmpty ? L10n.t("折叠详情", "Toggle") : text)**")
                    if !block.children.isEmpty {
                        render(block.children, indent: indent + 1)
                    }
                case .callout:
                    lines.append("\(pad)> \(block.calloutIcon) \(text)")
                case .quote:
                    lines.append("\(pad)> \(text)")
                case .codeBlock:
                    lines.append("\(pad)```\(block.codeLanguage)")
                    for codeLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
                        lines.append("\(pad)\(codeLine)")
                    }
                    lines.append("\(pad)```")
                case .equation:
                    lines.append("\(pad)$$\n\(pad)\(text)\n\(pad)$$")
                case .divider:
                    lines.append("\(pad)---")
                case .columnList:
                    for (idx, col) in block.columns.enumerated() {
                        lines.append("\(pad)#### \(L10n.t("分栏 \(idx + 1)", "Column \(idx + 1)"))")
                        render(col.blocks, indent: indent)
                    }
                case .inlineDatabase:
                    if let dbId = block.inlineDatabaseId, let db = databasesById[dbId] {
                        let rows = itemsByDatabaseId[dbId] ?? []
                        lines.append("")
                        lines.append("\(pad)### 📊 \(db.title)")
                        lines.append(contentsOf: renderDatabaseMarkdownTable(database: db, items: rows, pad: pad))
                        lines.append("")
                    } else {
                        let fallback = text.isEmpty ? L10n.t("内嵌数据库", "Embedded Database") : text
                        lines.append("\(pad)*[\(L10n.t("数据库", "Database")): \(fallback)]*")
                    }
                case .subpageLink:
                    let label = text.isEmpty ? L10n.t("子页面", "Sub-page") : text
                    if let target = block.targetPageId {
                        lines.append("\(pad)- [\(label)](aexus://workspace/\(target.uuidString))")
                    } else {
                        lines.append("\(pad)- [[\(label)]]")
                    }
                case .syncedBlock:
                    render(block.children, indent: indent)
                case .mindMapEmbed:
                    lines.append("\(pad)- 🧠 \(L10n.t("思维导图", "Mind Map")): \(text)")
                case .tableOfContents:
                    for heading in page.headings {
                        let hPad = String(repeating: "  ", count: max(0, heading.level - 1))
                        lines.append("\(pad)\(hPad)- \(heading.title)")
                    }
                case .bookmark:
                    let url = block.bookmarkURL ?? text
                    lines.append("\(pad)[\(text.isEmpty ? url : text)](\(url))")
                case .simpleTable:
                    let rows = block.tableRows
                    if let header = rows.first, !header.isEmpty {
                        lines.append("\(pad)| " + header.joined(separator: " | ") + " |")
                        lines.append("\(pad)| " + header.map { _ in "---" }.joined(separator: " | ") + " |")
                        for row in rows.dropFirst() {
                            lines.append("\(pad)| " + row.joined(separator: " | ") + " |")
                        }
                    }
                }

                if block.type != .toggle && block.type != .syncedBlock && !block.children.isEmpty {
                    render(block.children, indent: indent + 1)
                }
            }
        }

        render(page.blocks, indent: 0)
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static func renderDatabaseMarkdownTable(
        database: WorkspaceDatabase,
        items: [WorkspaceItem],
        pad: String
    ) -> [String] {
        let columnsById = Dictionary(uniqueKeysWithValues: database.columns.map { ($0.id, $0.name) })
        let visibleProps = database.properties.filter(\.isVisibleInTable)
        var headers = [L10n.t("标题", "Title"), L10n.t("状态", "Status"), L10n.t("优先级", "Priority")]
        headers.append(contentsOf: visibleProps.map(\.name))

        func escapeCell(_ s: String) -> String {
            s.replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var tableLines: [String] = []
        tableLines.append("\(pad)| " + headers.map(escapeCell).joined(separator: " | ") + " |")
        tableLines.append("\(pad)| " + headers.map { _ in "---" }.joined(separator: " | ") + " |")

        for item in items {
            let statusName = columnsById[item.columnId] ?? (item.isCompleted ? L10n.t("已完成", "Done") : L10n.t("进行中", "Open"))
            var cells = [
                item.title.isEmpty ? L10n.t("无标题", "Untitled") : item.title,
                statusName,
                item.priority == .none ? "-" : localizedPriorityLabel(item.priority)
            ]
            for prop in visibleProps {
                let val = item.propertyValues[prop.id]?.displayText(schema: prop) ?? ""
                cells.append(val)
            }
            tableLines.append("\(pad)| " + cells.map(escapeCell).joined(separator: " | ") + " |")
        }
        return tableLines
    }

    private static func localizedPriorityLabel(_ priority: TaskPriority) -> String {
        switch priority {
        case .none: return L10n.t("无", "None")
        case .low: return L10n.t("低", "Low")
        case .medium: return L10n.t("中", "Medium")
        case .high: return L10n.t("高", "High")
        }
    }

    // MARK: 3. Markdown Import (`Markdown -> BlockPage`)

    public static func parseMarkdownIntoPage(
        markdown: String,
        fallbackTitle: String = L10n.t("导入的页面", "Imported Page"),
        parentPageId: UUID? = nil
    ) -> BlockPage {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let rawLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var resolvedTitle = fallbackTitle
        var blocks: [PageBlock] = []
        var idx = 0
        var extractedTopTitle = false

        while idx < rawLines.count {
            let line = rawLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if !extractedTopTitle && trimmed.hasPrefix("# ") {
                let candidate = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    resolvedTitle = candidate
                    extractedTopTitle = true
                    idx += 1
                    continue
                }
            }

            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                var codeLines: [String] = []
                idx += 1
                while idx < rawLines.count {
                    if rawLines[idx].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        idx += 1
                        break
                    }
                    codeLines.append(rawLines[idx])
                    idx += 1
                }
                blocks.append(.codeBlock(codeLines.joined(separator: "\n"), language: lang.isEmpty ? "text" : lang))
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                blocks.append(.divider())
            } else if trimmed.hasPrefix("### ") {
                blocks.append(.heading3(String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading2(String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading1(String(trimmed.dropFirst(2))))
            } else if trimmed.lowercased().hasPrefix("- [x] ") {
                blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: true))
            } else if trimmed.hasPrefix("- [ ] ") {
                blocks.append(.todo(String(trimmed.dropFirst(6)), isChecked: false))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bulletList(String(trimmed.dropFirst(2))))
            } else if let dotRange = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                blocks.append(.numberedList(String(trimmed[dotRange.upperBound...])))
            } else if trimmed.hasPrefix("> ") {
                let body = String(trimmed.dropFirst(2))
                blocks.append(.quote(body))
            } else if !trimmed.isEmpty {
                blocks.append(.paragraph(line))
            }
            idx += 1
        }

        if blocks.isEmpty {
            blocks = [.paragraph("")]
        }

        return BlockPage(
            parentPageId: parentPageId,
            title: resolvedTitle,
            icon: "doc.richtext",
            coverStyle: BlockWorkspaceCoverPreset.paper.rawValue,
            blocks: blocks
        )
    }

    // MARK: 4. Note <-> BlockPage Bidirectional Conversion

    public static func makeBlockPage(from note: Note, parentPageId: UUID? = nil) -> BlockPage {
        BlockPage.fromNote(note, parentPageId: parentPageId)
    }

    public static func makeNote(from page: BlockPage, fallbackFolderId: UUID) -> Note {
        page.toNote(folderId: fallbackFolderId)
    }

    // MARK: 5. BlockPage -> Standalone MindMapDocument Compiler

    /// Compiles a structured `BlockPage` (headings, toggles, todos, callouts, multi-column blocks) into an XMind `MindMapDocument`
    /// with full `linkedBlockPageId` provenance back to `page.id`.
    public static func compileToMindMap(_ page: BlockPage) -> MindMapDocument {
        BlockWorkspaceBridge.compileToMindMap(page)
    }
}
