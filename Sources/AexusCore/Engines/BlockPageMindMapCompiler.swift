import Foundation

public extension BlockWorkspaceBridge {
    private static let rainbowBranchHexes: [String] = [
        "#007AFF", "#AF52DE", "#00C7BE", "#34C759", "#FF9500", "#FF2D55", "#5856D6"
    ]

    static func compileToMindMap(_ page: BlockPage) -> MindMapDocument {
        let now = Date()
        let rootId = UUID()
        var nodes: [MindMapNodeModel] = [
            MindMapNodeModel(
                id: rootId,
                parentId: nil,
                title: page.displayTitle,
                noteText: page.pageDescription,
                linkedNoteId: page.linkedNoteId,
                linkedBlockPageId: page.id,
                createdAt: now,
                updatedAt: now
            )
        ]

        // Stack of `(headingLevel, nodeId)` so H1 -> H2 -> H3 & body bullets nest naturally
        var sectionStack: [(level: Int, nodeId: UUID)] = [(0, rootId)]
        var topBranchCounter = 0

        func currentSectionParent(forHeadingLevel level: Int?) -> UUID {
            if let level {
                while let last = sectionStack.last, last.level >= level && sectionStack.count > 1 {
                    sectionStack.removeLast()
                }
                return sectionStack.last?.nodeId ?? rootId
            }
            return sectionStack.last?.nodeId ?? rootId
        }

        func appendBlocks(_ items: [PageBlock], forcedParentId: UUID?, inheritedHex: String?) {
            for (idx, block) in items.enumerated() {
                if block.type == .divider || block.type == .tableOfContents {
                    continue
                }
                if block.type == .columnList {
                    for (colIdx, col) in block.columns.enumerated() {
                        let colNodeId = UUID()
                        let branchHex = inheritedHex ?? rainbowBranchHexes[(topBranchCounter + colIdx) % rainbowBranchHexes.count]
                        let parent = forcedParentId ?? currentSectionParent(forHeadingLevel: nil)
                        nodes.append(
                            MindMapNodeModel(
                                id: colNodeId,
                                parentId: parent,
                                title: "分栏 \(colIdx + 1)",
                                colorHex: branchHex,
                                sortOrder: idx * 10 + colIdx,
                                linkedBlockPageId: page.id,
                                createdAt: now,
                                updatedAt: now
                            )
                        )
                        appendBlocks(col.blocks, forcedParentId: colNodeId, inheritedHex: branchHex)
                    }
                    continue
                }
                if block.type == .syncedBlock {
                    appendBlocks(block.children, forcedParentId: forcedParentId, inheritedHex: inheritedHex)
                    continue
                }

                let rawText = block.ownPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawText.isEmpty || !block.children.isEmpty else { continue }

                let parentId: UUID
                if let forcedParentId {
                    parentId = forcedParentId
                } else if let hLevel = block.type.headingLevel {
                    parentId = currentSectionParent(forHeadingLevel: hLevel)
                } else {
                    parentId = currentSectionParent(forHeadingLevel: nil)
                }

                let branchHex: String
                if parentId == rootId {
                    branchHex = rainbowBranchHexes[topBranchCounter % rainbowBranchHexes.count]
                    topBranchCounter += 1
                } else {
                    branchHex = inheritedHex ?? rainbowBranchHexes[max(0, topBranchCounter - 1) % rainbowBranchHexes.count]
                }

                let marker: MindMapMarker?
                switch block.type {
                case .todo:
                    marker = block.isChecked ? .task100 : .task0
                case .callout:
                    marker = .idea
                default:
                    marker = nil
                }

                let nodeTitle = rawText.isEmpty ? block.type.displayName : String(rawText.prefix(120))
                let nodeNote = rawText.count > 120 ? rawText : ""
                let nodeId = UUID()
                nodes.append(
                    MindMapNodeModel(
                        id: nodeId,
                        parentId: parentId,
                        title: nodeTitle,
                        noteText: nodeNote,
                        marker: marker,
                        colorHex: branchHex,
                        hyperlinkURL: block.bookmarkURL,
                        equationLatex: block.type == .equation ? rawText : nil,
                        sortOrder: nodes.count,
                        linkedBlockPageId: page.id,
                        createdAt: now,
                        updatedAt: now
                    )
                )

                if let hLevel = block.type.headingLevel, forcedParentId == nil {
                    sectionStack.append((hLevel, nodeId))
                }

                if !block.children.isEmpty {
                    appendBlocks(block.children, forcedParentId: nodeId, inheritedHex: branchHex)
                }
            }
        }

        appendBlocks(page.blocks, forcedParentId: nil, inheritedHex: nil)

        // Ensure a blank page still produces an immediately usable starter map
        if nodes.count == 1 {
            for (idx, label) in ["核心目标", "关键要点", "下一步行动"].enumerated() {
                nodes.append(
                    MindMapNodeModel(
                        parentId: rootId,
                        title: label,
                        colorHex: rainbowBranchHexes[idx % rainbowBranchHexes.count],
                        sortOrder: idx + 1,
                        linkedBlockPageId: page.id,
                        createdAt: now,
                        updatedAt: now
                    )
                )
            }
        }

        return MindMapDocument(
            title: page.displayTitle,
            icon: "arrow.triangle.branch",
            folderId: page.folderId,
            structureRaw: MindMapStructure.mindMap.rawValue,
            themeId: "classicPaper",
            rootNodeId: rootId,
            nodes: nodes,
            linkedNoteId: page.linkedNoteId,
            isFavorite: page.isFavorite,
            createdAt: now,
            updatedAt: now
        )
    }
}
