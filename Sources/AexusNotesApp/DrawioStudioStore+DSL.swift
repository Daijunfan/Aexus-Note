import Foundation
import AexusCore

extension DrawioStudioStore {
    // MARK: - Unified Bidirectional Canvas DSL (`AexusCanvasDSL`)

    public func exportDSL() -> String {
        guard let diag = activeDiagram else {
            return AexusCanvasDSL.format(CanvasDSLDocument(kind: .diagram, title: L10n.t("未命名节点流图", "Untitled Node Flow")))
        }
        let bindings = (try? repository?.fetchBindings(forDiagram: diag.id)) ?? []
        var dslDoc = (try? AexusCanvasDSL.parseDrawioXML(diag.xmlContent, noteBindings: bindings))
            ?? CanvasDSLDocument(kind: .diagram, title: diag.title)
        if dslDoc.title == "Untitled Diagram" || dslDoc.title.isEmpty {
            dslDoc.title = diag.title
        }
        return AexusCanvasDSL.format(dslDoc)
    }

    @discardableResult
    public func applyDSL(_ text: String, isDark: Bool) -> Result<Void, [CanvasDSLDiagnostic]> {
        switch AexusCanvasDSL.parse(text) {
        case .failure(let diagnostics):
            return .failure(diagnostics)
        case .success(let parsed):
            var diagramDoc = parsed.kind == .diagram ? parsed : AexusCanvasDSL.convert(parsed, to: .diagram)
            let activeNotes = appState?.activeNoteSummaries.filter { !$0.isDeleted } ?? []
            let uniqueNoteIdByLowerTitle: [String: UUID] = {
                var grouped: [String: [UUID]] = [:]
                for note in activeNotes {
                    let key = note.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !key.isEmpty {
                        grouped[key, default: []].append(note.id)
                    }
                }
                var unique: [String: UUID] = [:]
                for (k, ids) in grouped where ids.count == 1 {
                    unique[k] = ids[0]
                }
                return unique
            }()
            func resolveNodeNoteIds(_ nodes: [CanvasDSLNode]) -> [CanvasDSLNode] {
                nodes.map { node in
                    var copy = node
                    if copy.linkedNoteId == nil, let noteTitle = copy.linkedNoteTitle {
                        let key = noteTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if !key.isEmpty {
                            copy.linkedNoteId = uniqueNoteIdByLowerTitle[key]
                        }
                    }
                    if !copy.children.isEmpty {
                        copy.children = resolveNodeNoteIds(copy.children)
                    }
                    return copy
                }
            }
            diagramDoc.nodes = resolveNodeNoteIds(diagramDoc.nodes)

            if activeDiagram == nil {
                let rawTitle = diagramDoc.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let initialTitle = (rawTitle.isEmpty || rawTitle == "Untitled Canvas" || rawTitle == "Untitled Diagram")
                    ? L10n.t("未命名节点流图", "Untitled Node Flow")
                    : rawTitle
                _ = createBlankDiagram(
                    title: initialTitle,
                    folderId: appState?.resolvedCreationFolderId(),
                    isDark: isDark
                )
            }
            guard let repository, let diag = activeDiagram else {
                return .success(())
            }

            do {
                var updated = try repository.fetchDiagram(id: diag.id) ?? diag
                let trimmedTitle = diagramDoc.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedTitle.isEmpty,
                   trimmedTitle != "Untitled Canvas",
                   trimmedTitle != "Untitled Diagram" {
                    updated.title = trimmedTitle
                }
                let xml = try AexusCanvasDSL.applyingDrawioDSL(diagramDoc, to: updated.xmlContent)
                let hasCanvasChanges = xml != updated.xmlContent
                if hasCanvasChanges {
                    updated.xmlContent = xml
                    let projection = try AexusCanvasDSL.parseDrawioXML(xml)
                    updated.svgPreview = AexusCanvasDSL.renderSVG(projection, isDark: isDark)
                }
                let saved = try repository.saveDiagram(updated, indexBindings: hasCanvasChanges)
                if hasCanvasChanges { acknowledgeDiagramReplacement(id: diag.id) }
                reloadDiagramsAndBindings()
                if hasCanvasChanges {
                    selectDiagram(id: diag.id, isDark: isDark, forceReload: true, skipPreFlush: true)
                }
                appState?.showToast(
                    L10n.t("已从 DSL 更新节点流图（\(saved.nodeCount) 个节点）", "Updated Node Flow from DSL (\(saved.nodeCount) nodes)"),
                    icon: "chevron.left.forwardslash.chevron.right"
                )
            } catch {
                return .failure([CanvasDSLDiagnostic(line: 1, column: 1, severity: .error, message: error.localizedDescription)])
            }
            return .success(())
        }
    }

    @discardableResult
    public func createFromDSLTemplate(_ template: CanvasDSLBuiltInTemplate, isDark: Bool) -> DrawioDiagram? {
        guard let repository,
              case .success(let parsed) = AexusCanvasDSL.applyTemplate(template.rawValue) else {
            return nil
        }
        let diagramDoc = parsed.kind == .diagram ? parsed : AexusCanvasDSL.convert(parsed, to: .diagram)
        let xml = AexusCanvasDSL.toDrawioXML(diagramDoc)
        let svg = AexusCanvasDSL.renderSVG(diagramDoc, isDark: isDark)
        let folderId = appState?.resolvedCreationFolderId()
        let flatNodes = Self.flattenDSLNodes(diagramDoc.nodes)

        do {
            let created = try repository.createDiagram(
                title: diagramDoc.title,
                folderId: folderId,
                xmlContent: xml,
                svgPreview: svg,
                icon: "flowchart",
                accentHex: "#0284C7",
                autoBindNewNodes: true,
                syncEdgesToNoteLinks: true
            )
            try repository.saveDiagramSnapshotAndBindings(
                diagramId: created.id,
                xmlContent: xml,
                svgPreview: svg,
                nodeCount: max(created.nodeCount, flatNodes.count + diagramDoc.groups.count),
                edgeCount: diagramDoc.edges.count,
                pageCount: max(1, diagramDoc.pages.count),
                bindings: []
            )
            reloadDiagramsAndBindings()
            selectDiagram(id: created.id, isDark: isDark, forceReload: true, skipPreFlush: true)
            appState?.showToast(
                L10n.t("已创建 DSL 模板「\(created.title)」", "Created DSL template \"\(created.title)\""),
                icon: "sparkles"
            )
            return created
        } catch {
            appState?.showToast(
                L10n.t("创建 DSL 模板失败：\(error.localizedDescription)", "DSL template creation failed: \(error.localizedDescription)"),
                icon: "exclamationmark.triangle.fill",
                isError: true
            )
            return nil
        }
    }

    private static func flattenDSLNodes(_ nodes: [CanvasDSLNode]) -> [CanvasDSLNode] {
        var result: [CanvasDSLNode] = []
        for node in nodes {
            result.append(node)
            if !node.children.isEmpty {
                result.append(contentsOf: flattenDSLNodes(node.children))
            }
        }
        return result
    }
}
