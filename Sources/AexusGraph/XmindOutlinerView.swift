import Foundation
import SwiftUI
import AexusCore

// MARK: - Xmind Outliner View (Synchronized Collapsible Tree Outline)

/// Genuine Xmind Outliner mode synced directly with the Notes Mind Map graph.
/// Displays hierarchical branches with theme rainbow accents, markers, inline quick-rename,
/// silky expand/collapse animations, and 1-click child/sibling creation.
struct XmindOutlinerView: View {
    let graph: KnowledgeGraph
    let folders: [Folder]
    let theme: XmindColorTheme
    let branchColorMode: XmindBranchColorMode
    let palette: DiagramCanvasPalette
    let fontFamily: XmindFontFamily
    let numberingStyle: XmindNumberingStyle
    @ObservedObject var styleStore: XmindNodeStyleStore
    @Binding var collapsedNodeIds: Set<UUID>
    @Binding var focusedNodeId: UUID?
    let onSelectNote: (UUID) -> Void
    let onPreviewNote: ((UUID) -> Void)?
    let onAddChild: ((UUID) -> Void)?
    let onAddSibling: ((UUID) -> Void)?
    let onRenameNote: ((UUID, String) -> Void)?
    let onDisconnectNotes: ((UUID, UUID) -> Void)?
    let onDeleteNote: ((UUID) -> Void)?

    @State private var inlineRenameId: UUID? = nil
    @State private var inlineRenameText: String = ""
    @FocusState private var isRenameFieldFocused: Bool

    private struct OutlineRow: Identifiable {
        let id: String
        let node: GraphNode
        let parentId: UUID?
        let depth: Int
        let hasChildren: Bool
        let childCount: Int
    }

    private var rows: (treeRows: [OutlineRow], orphanRows: [OutlineRow]) {
        guard !graph.nodes.isEmpty else { return ([], []) }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        var connected = Set<UUID>()
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
            connected.insert(edge.sourceId)
            connected.insert(edge.targetId)
        }
        let customOrder = styleStore.siblingOrderByNodeId
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                if let lOrd = customOrder[lhs], let rOrd = customOrder[rhs], lOrd != rOrd {
                    return lOrd < rOrd
                }
                return (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }

        var roots = graph.nodes
            .filter { connected.contains($0.id) && inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)

        if roots.isEmpty, let fallback = graph.nodes.first(where: { connected.contains($0.id) }) {
            roots = [fallback.id]
        }

        var treeRows: [OutlineRow] = []
        var visited = Set<UUID>()

        func walk(_ id: UUID, parentId: UUID?, depth: Int) {
            guard visited.insert(id).inserted, let node = nodeById[id] else { return }
            let kids = (outMap[id] ?? []).filter { !visited.contains($0) && nodeById[$0] != nil }
            treeRows.append(
                OutlineRow(
                    id: "\(parentId?.uuidString ?? "root")->\(id.uuidString)",
                    node: node,
                    parentId: parentId,
                    depth: depth,
                    hasChildren: !kids.isEmpty,
                    childCount: kids.count
                )
            )
            if !collapsedNodeIds.contains(id) {
                for childId in kids {
                    walk(childId, parentId: id, depth: depth + 1)
                }
            }
        }

        for r in roots {
            walk(r, parentId: nil, depth: 0)
        }

        let orphans = graph.nodes
            .filter { !visited.contains($0.id) }
            .sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
            .map {
                OutlineRow(
                    id: "orphan-\($0.id.uuidString)",
                    node: $0,
                    parentId: nil,
                    depth: 0,
                    hasChildren: false,
                    childCount: 0
                )
            }

        return (treeRows, orphans)
    }

    var body: some View {
        let computed = rows
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if !computed.treeRows.isEmpty {
                    ForEach(computed.treeRows) { row in
                        outlineRowView(row)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .top)),
                                removal: .opacity
                            ))
                    }
                }

                if !computed.orphanRows.isEmpty {
                    if !computed.treeRows.isEmpty {
                        HStack(spacing: 8) {
                            Text("UNLINKED TOPICS")
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(palette.tertiaryText)
                            Rectangle()
                                .fill(palette.hudBorder)
                                .frame(height: 0.75)
                        }
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                        .padding(.horizontal, 8)
                    }

                    ForEach(computed.orphanRows) { row in
                        outlineRowView(row)
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 26)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .animation(.spring(response: 0.30, dampingFraction: 0.84), value: collapsedNodeIds)
            .animation(.spring(response: 0.30, dampingFraction: 0.84), value: graph.nodes.count)
        }
        .background(palette.canvasBackground)
    }

    private func outlineRowView(_ row: OutlineRow) -> some View {
        let node = row.node
        let accentHex = styleStore.resolvedAccentHex(for: node, theme: theme, branchColorMode: branchColorMode)
        let accent = GraphTheme.swiftUIColor(hex: accentHex)
        let marker = styleStore.markerByNodeId[node.id]
        let isFocused = (focusedNodeId == node.id)
        let isCollapsed = collapsedNodeIds.contains(node.id)
        let isRootHero = (row.depth == 0 && row.hasChildren)

        return HStack(spacing: 8) {
            // Subtle vertical tree guide bars for nested items
            if row.depth > 0 {
                HStack(spacing: 22) {
                    ForEach(0..<row.depth, id: \.self) { _ in
                        Rectangle()
                            .fill(accent.opacity(palette.isDark ? 0.24 : 0.20))
                            .frame(width: 1.5, height: 32)
                    }
                }
                .padding(.leading, 8)
            }

            // Disclosure chevron
            if row.hasChildren {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        if isCollapsed {
                            collapsedNodeIds.remove(node.id)
                        } else {
                            collapsedNodeIds.insert(node.id)
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Circle()
                    .fill(accent.opacity(0.85))
                    .frame(width: 6.5, height: 6.5)
                    .frame(width: 20, height: 20)
            }

            if let marker {
                Image(systemName: marker.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
            }

            // Title / Inline Rename Editor
            VStack(alignment: .leading, spacing: 2) {
                if inlineRenameId == node.id {
                    TextField("Topic title…", text: $inlineRenameText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: isRootHero ? 16 : 14, weight: isRootHero ? .bold : .semibold))
                        .focused($isRenameFieldFocused)
                        .onAppear {
                            DispatchQueue.main.async { isRenameFieldFocused = true }
                        }
                        .onSubmit {
                            commitRename()
                        }
                } else {
                    HStack(spacing: 8) {
                        let numbersMap = XmindNumberingEngine.computeNumbers(in: graph, style: numberingStyle, customOrder: styleStore.siblingOrderByNodeId)
                        if let num = numbersMap[node.id], !num.isEmpty {
                            Text(num)
                                .font(.system(size: isRootHero ? 15 : 13, weight: .bold, design: .rounded))
                                .foregroundStyle(isRootHero ? Color.white.opacity(0.9) : accent)
                        }

                        Text(node.displayTitle)
                            .font(.system(size: isRootHero ? 16.5 : (row.depth == 1 ? 14.5 : 13.5), weight: isRootHero ? .bold : (row.depth == 1 ? .semibold : .medium), design: fontFamily.swiftUIDesign))
                            .foregroundStyle(isRootHero ? Color.white : palette.primaryText)
                            .lineLimit(1)

                        if let eqRaw = styleStore.equation(for: node.id), !eqRaw.isEmpty {
                            Text(XmindLaTeXFormatter.prettyMath(eqRaw))
                                .font(.system(size: 11.5, weight: .medium, design: .serif))
                                .foregroundStyle(isRootHero ? Color.white.opacity(0.9) : accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(isRootHero ? Color.white.opacity(0.18) : accent.opacity(0.12)))
                        }

                        ForEach(styleStore.labels(for: node.id).prefix(2), id: \.self) { lbl in
                            Text(lbl)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isRootHero ? Color.white : accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(isRootHero ? Color.white.opacity(0.18) : accent.opacity(0.12)))
                        }

                        if let task = styleStore.task(for: node.id) {
                            Text("\(task.progress)%")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(task.isOverdue ? Color.red : (isRootHero ? Color.white : accent))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(task.isOverdue ? Color.red.opacity(0.14) : (isRootHero ? Color.white.opacity(0.18) : accent.opacity(0.12))))
                        }

                        let sid = styleStore.activeSheetId
                        if let c = styleStore.callout(for: node.id, inSheet: sid) {
                            Text("💬 \(c.text)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GraphTheme.swiftUIColor(hex: c.colorHex))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(GraphTheme.swiftUIColor(hex: c.colorHex).opacity(0.14)))
                                .lineLimit(1)
                        }

                        if let b = styleStore.boundary(for: node.id, inSheet: sid) {
                            Text(b.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GraphTheme.swiftUIColor(hex: b.colorHex))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(GraphTheme.swiftUIColor(hex: b.colorHex).opacity(0.14)))
                        }

                        if let s = styleStore.summary(for: node.id, inSheet: sid) {
                            Text("} \(s.title)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(GraphTheme.swiftUIColor(hex: s.colorHex))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(GraphTheme.swiftUIColor(hex: s.colorHex).opacity(0.14)))
                        }

                        if isCollapsed && row.childCount > 0 {
                            Text("+\(row.childCount)")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(accent))
                        }
                    }
                }

                if !node.snippet.isEmpty && !isRootHero && inlineRenameId != node.id {
                    Text(node.snippet)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 10)

            // Quick inline actions (minimal, quiet)
            HStack(spacing: 4) {
                if let onAddChild {
                    Button {
                        onAddChild(node.id)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isRootHero ? Color.white.opacity(0.9) : palette.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(isRootHero ? Color.white.opacity(0.16) : palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .help("Add Child Topic")
                }

                Button {
                    onSelectNote(node.id)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isRootHero ? Color.white.opacity(0.9) : palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(isRootHero ? Color.white.opacity(0.16) : palette.chipFill))
                }
                .buttonStyle(.plain)
                .help("Open Note in Editor")
            }
            .opacity(isFocused || isRootHero ? 1.0 : 0.65)
        }
        .padding(.horizontal, isRootHero ? 16 : 12)
        .padding(.vertical, isRootHero ? 12 : 8.5)
        .background(
            RoundedRectangle(cornerRadius: isRootHero ? 12 : 9, style: .continuous)
                .fill(
                    isRootHero
                        ? AnyShapeStyle(LinearGradient(
                            colors: [
                                GraphTheme.swiftUIColor(hex: theme.centralTopicHex),
                                GraphTheme.swiftUIColor(hex: theme.centralTopicSecondaryHex)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        : AnyShapeStyle(isFocused ? accent.opacity(palette.isDark ? 0.16 : 0.09) : palette.cardFill)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: isRootHero ? 12 : 9, style: .continuous)
                .strokeBorder(
                    isRootHero
                        ? Color.clear
                        : (isFocused ? accent.opacity(0.75) : palette.hudBorder),
                    lineWidth: isFocused ? 1.4 : 0.75
                )
        )
        .shadow(
            color: isRootHero ? GraphTheme.swiftUIColor(hex: theme.centralTopicHex).opacity(0.24) : Color.black.opacity(palette.isDark ? 0.16 : 0.03),
            radius: isRootHero ? 10 : 3,
            y: isRootHero ? 3 : 1
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if onRenameNote != nil {
                inlineRenameId = node.id
                inlineRenameText = node.title
            } else {
                onSelectNote(node.id)
            }
        }
        .onTapGesture {
            if inlineRenameId != nil && inlineRenameId != node.id {
                commitRename()
            }
            if let onPreviewNote {
                onPreviewNote(node.id)
            } else {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    focusedNodeId = (focusedNodeId == node.id) ? nil : node.id
                }
            }
        }
        .contextMenu {
            Button {
                onSelectNote(node.id)
            } label: {
                Label("Open Note in Editor", systemImage: "arrow.up.right.square")
            }

            if onRenameNote != nil {
                Button {
                    inlineRenameId = node.id
                    inlineRenameText = node.title
                } label: {
                    Label("Rename Topic", systemImage: "pencil")
                }
            }

            if let onAddChild {
                Button {
                    onAddChild(node.id)
                } label: {
                    Label("Add Child Topic", systemImage: "plus.rectangle.on.rectangle")
                }
            }

            if let onAddSibling {
                Button {
                    onAddSibling(node.id)
                } label: {
                    Label("Add Sibling Topic", systemImage: "rectangle.stack.badge.plus")
                }
            }

            Divider()

            Menu("Topic Color") {
                ForEach(XmindColorTheme.customColorSwatches, id: \.hex) { swatch in
                    Button {
                        styleStore.setCustomColor(swatch.hex, for: node.id)
                    } label: {
                        Text(swatch.name)
                    }
                }
                Divider()
                Button("Reset to Theme Color") {
                    styleStore.setCustomColor(nil, for: node.id)
                }
            }

            Menu("Marker") {
                ForEach(XmindTopicMarker.allCases) { m in
                    Button {
                        styleStore.setMarker(m, for: node.id)
                    } label: {
                        Label(m.displayName, systemImage: m.systemImage)
                    }
                }
                if marker != nil {
                    Divider()
                    Button("Clear Marker") {
                        styleStore.setMarker(nil, for: node.id)
                    }
                }
            }

            if let parentId = row.parentId, let onDisconnectNotes {
                Divider()
                Button(role: .destructive) {
                    onDisconnectNotes(parentId, node.id)
                } label: {
                    Label("Detach from Parent", systemImage: "link.badge.minus")
                }
            }

            if let onDeleteNote {
                Divider()
                Button(role: .destructive) {
                    onDeleteNote(node.id)
                } label: {
                    Label("Move Note to Trash", systemImage: "trash")
                }
            }
        }
    }

    private func commitRename() {
        guard let id = inlineRenameId else { return }
        let trimmed = inlineRenameText.trimmingCharacters(in: .whitespacesAndNewlines)
        inlineRenameId = nil
        inlineRenameText = ""
        if !trimmed.isEmpty {
            onRenameNote?(id, trimmed)
        }
    }
}
