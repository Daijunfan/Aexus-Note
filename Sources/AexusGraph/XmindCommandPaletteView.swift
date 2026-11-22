import Foundation
import SwiftUI
import AexusCore

// MARK: - 1. Xmind SVIP Spotlight Command Palette (⌘⇧P — 35+ Instant Power-User Actions)

public struct XmindPaletteCommand: Identifiable {
    public let id: String
    public let title: String
    public let category: String
    public let systemImage: String
    public let shortcutHint: String
    public let action: () -> Void
}

struct XmindCommandPaletteView: View {
    let commands: [XmindPaletteCommand]
    let palette: DiagramCanvasPalette
    let onClose: () -> Void

    @State private var query: String = ""
    @State private var highlightedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    private var filtered: [XmindPaletteCommand] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return commands }
        return commands.filter { cmd in
            cmd.title.lowercased().contains(q) || cmd.category.lowercased().contains(q)
        }
    }

    var body: some View {
        let list = filtered
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                TextField("Type a command (Pitch, Gantt, SWOT, Sketch, Fishbone, Export…)", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.primaryText)
                    .focused($isSearchFocused)
                    .onSubmit {
                        if !list.isEmpty {
                            let idx = min(max(0, highlightedIndex), list.count - 1)
                            let cmd = list[idx]
                            onClose()
                            cmd.action()
                        }
                    }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onClose) {
                    Text("ESC")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Rectangle().fill(palette.hudBorder).frame(height: 0.75)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, cmd in
                        let selected = idx == min(highlightedIndex, max(0, list.count - 1))
                        Button {
                            onClose()
                            cmd.action()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: cmd.systemImage)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(selected ? .white : Color.accentColor)
                                    .frame(width: 24, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.12)))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cmd.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(selected ? .white : palette.primaryText)
                                    Text(cmd.category)
                                        .font(.system(size: 10))
                                        .foregroundStyle(selected ? Color.white.opacity(0.78) : palette.tertiaryText)
                                }
                                Spacer()
                                if !cmd.shortcutHint.isEmpty {
                                    Text(cmd.shortcutHint)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(selected ? Color.white.opacity(0.92) : palette.secondaryText)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2.5)
                                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(selected ? Color.white.opacity(0.18) : palette.chipFill))
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color.accentColor : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { h in if h { highlightedIndex = idx } }
                    }
                    if list.isEmpty {
                        Text("No matching Xmind SVIP commands")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.tertiaryText)
                            .padding(.vertical, 24)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 340)
        }
        .frame(width: 520)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.toolbarBackground))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.20), radius: 28, y: 12)
        .onAppear {
            highlightedIndex = 0
            DispatchQueue.main.async { isSearchFocused = true }
        }
        .onChange(of: query) { _, _ in highlightedIndex = 0 }
    }
}

// MARK: - 2. Xmind SVIP Executive Template Gallery Overlay (8 Curated Templates)

struct XmindTemplateGalleryView: View {
    let palette: DiagramCanvasPalette
    let onSelectTemplate: (XmindSVIPTemplate) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.3.group.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Xmind SVIP Template Gallery")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(palette.primaryText)
                        Text("1-click executive mind maps with structure, theme, markers, boundaries & schedules")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(XmindSVIPTemplate.allCases) { tpl in
                    let pHex = tpl.sticker.primaryHex
                    let sHex = tpl.sticker.secondaryHex
                    Button {
                        onSelectTemplate(tpl)
                        onClose()
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(LinearGradient(colors: [GraphTheme.swiftUIColor(hex: pHex), GraphTheme.swiftUIColor(hex: sHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 40, height: 40)
                                Image(systemName: tpl.sticker.systemImage)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 5) {
                                    Text(tpl.title)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(tpl.category)
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(GraphTheme.swiftUIColor(hex: pHex))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(GraphTheme.swiftUIColor(hex: pHex).opacity(0.14)))
                                }
                                Text(tpl.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Label(tpl.recommendedDirection.compactMenuLabel, systemImage: tpl.recommendedDirection.systemImage)
                                    Text("·")
                                    Text(tpl.recommendedTheme.displayName)
                                }
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.tertiaryText)
                            }
                        }
                        .padding(11)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 0.9))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .frame(width: 640)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.toolbarBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.18), radius: 28, y: 10)
    }
}

// MARK: - 3. Xmind SVIP Map Health & Executive Insights Dashboard

public struct XmindMapAnalytics: Equatable, Sendable {
    public let totalTopics: Int
    public let totalConnections: Int
    public let maxDepth: Int
    public let depthHistogram: [(depth: Int, count: Int)]
    public let orphanTopics: [GraphNode]
    public let scheduledTaskCount: Int
    public let completedTaskCount: Int
    public let overdueTaskCount: Int
    public let averageProgress: Int
    public let annotationCount: Int
    public let balanceScore: Int

    public static func == (lhs: XmindMapAnalytics, rhs: XmindMapAnalytics) -> Bool {
        lhs.totalTopics == rhs.totalTopics
            && lhs.totalConnections == rhs.totalConnections
            && lhs.maxDepth == rhs.maxDepth
            && lhs.depthHistogram.count == rhs.depthHistogram.count
            && zip(lhs.depthHistogram, rhs.depthHistogram).allSatisfy { $0.depth == $1.depth && $0.count == $1.count }
            && lhs.orphanTopics == rhs.orphanTopics
            && lhs.scheduledTaskCount == rhs.scheduledTaskCount
            && lhs.completedTaskCount == rhs.completedTaskCount
            && lhs.overdueTaskCount == rhs.overdueTaskCount
            && lhs.averageProgress == rhs.averageProgress
            && lhs.annotationCount == rhs.annotationCount
            && lhs.balanceScore == rhs.balanceScore
    }

    public static func compute(
        graph: KnowledgeGraph,
        tasks: [UUID: XmindTaskInfo],
        annotationCount: Int
    ) -> XmindMapAnalytics {
        let total = graph.nodes.count
        let maxD = graph.nodes.map(\.layerIndex).max() ?? 0
        var countsByDepth: [Int: Int] = [:]
        for n in graph.nodes { countsByDepth[n.layerIndex, default: 0] += 1 }
        let hist = (0...max(0, maxD)).map { ($0, countsByDepth[$0, default: 0]) }
        let orphans = graph.nodes.filter { $0.degree == 0 }
        let taskVals = Array(tasks.values)
        let sched = taskVals.count
        let done = taskVals.filter { $0.progress >= 100 }.count
        let overdue = taskVals.filter(\.isOverdue).count
        let avgP = sched == 0 ? 0 : Int((Double(taskVals.reduce(0) { $0 + $1.progress }) / Double(sched)).rounded())

        let leftCount = graph.nodes.filter { $0.branchSide < 0 }.count
        let rightCount = graph.nodes.filter { $0.branchSide > 0 }.count
        let sided = leftCount + rightCount
        let balance: Int = sided == 0 ? 100 : max(20, 100 - Int((Double(abs(leftCount - rightCount)) / Double(sided)) * 100.0))

        return XmindMapAnalytics(
            totalTopics: total,
            totalConnections: graph.edges.count,
            maxDepth: total == 0 ? 0 : (maxD + 1),
            depthHistogram: hist,
            orphanTopics: orphans,
            scheduledTaskCount: sched,
            completedTaskCount: done,
            overdueTaskCount: overdue,
            averageProgress: avgP,
            annotationCount: annotationCount,
            balanceScore: balance
        )
    }
}

struct XmindMapInsightsView: View {
    let graph: KnowledgeGraph
    let palette: DiagramCanvasPalette
    @ObservedObject var styleStore: XmindNodeStyleStore
    let onFocusTopic: (UUID) -> Void
    let onClose: () -> Void

    var body: some View {
        let activeSheetId = styleStore.activeSheetId
        let activeNodeIds = Set(graph.nodes.map(\.id))
        let annCount = styleStore.boundaries(forSheet: activeSheetId).count
            + styleStore.summaries(forSheet: activeSheetId).count
            + styleStore.relationships(forSheet: activeSheetId).count
            + styleStore.callouts(forSheet: activeSheetId).count
            + styleStore.stickerByNodeId.keys.filter { activeNodeIds.contains($0) }.count
        let scopedTasks = styleStore.taskByNodeId.filter { activeNodeIds.contains($0.key) }
        let stats = XmindMapAnalytics.compute(graph: graph, tasks: scopedTasks, annotationCount: annCount)
        let maxBar = max(1, stats.depthHistogram.map(\.count).max() ?? 1)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                    Text("Mind Map Insights & Health")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(palette.primaryText)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }

            // KPI Cards
            HStack(spacing: 8) {
                kpiTile("Topics", value: "\(stats.totalTopics)", icon: "circle.hexagongrid.fill", hex: "#3B82F6")
                kpiTile("Depth", value: "\(stats.maxDepth)L", icon: "list.bullet.indent", hex: "#8B5CF6")
                kpiTile("Balance", value: "\(stats.balanceScore)%", icon: "scale.3d", hex: "#10B981")
                kpiTile("Tasks", value: stats.scheduledTaskCount > 0 ? "\(stats.averageProgress)%" : "—", icon: "chart.bar.xaxis", hex: stats.overdueTaskCount > 0 ? "#EF4444" : "#F59E0B")
            }

            // Hierarchy Depth Distribution Bar Chart
            VStack(alignment: .leading, spacing: 6) {
                Text("HIERARCHY DEPTH DISTRIBUTION")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(palette.tertiaryText)
                ForEach(stats.depthHistogram, id: \.depth) { item in
                    HStack(spacing: 8) {
                        Text(item.depth == 0 ? "Root" : "Level \(item.depth)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 52, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.chipFill)
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.85))
                                    .frame(width: max(8, geo.size.width * CGFloat(item.count) / CGFloat(maxBar)))
                            }
                        }
                        .frame(height: 10)
                        Text("\(item.count)")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(palette.primaryText)
                            .frame(width: 26, alignment: .trailing)
                    }
                }
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardFill))

            if !stats.orphanTopics.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("FLOATING UNLINKED TOPICS (\(stats.orphanTopics.count))")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.tertiaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(stats.orphanTopics.prefix(8)) { node in
                                Button {
                                    onFocusTopic(node.id)
                                    onClose()
                                } label: {
                                    Text(node.displayTitle)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            HStack {
                Text("\(stats.annotationCount) annotations · \(stats.totalConnections) links")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Button(action: onClose) {
                    Text("Done")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 470)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(palette.toolbarBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.55 : 0.18), radius: 28, y: 10)
    }

    private func kpiTile(_ title: String, value: String, icon: String, hex: String) -> some View {
        let accent = GraphTheme.swiftUIColor(hex: hex)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                Spacer()
            }
            Text(value)
                .font(.system(size: 18, weight: .bold).monospacedDigit())
                .foregroundStyle(palette.primaryText)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.secondaryText)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.cardFill))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 0.75))
    }
}

// MARK: - 4. Xmind SVIP Multi-Sheet Bottom Workspace Tab Bar

struct XmindMultiSheetBarView: View {
    @ObservedObject var styleStore: XmindNodeStyleStore
    let validNoteIds: Set<UUID>?
    let palette: DiagramCanvasPalette
    let onSelectSheet: (XmindCanvasSheet) -> Void
    let onAddSheet: () -> Void

    @State private var renamingSheetId: UUID? = nil
    @State private var renameDraft: String = ""

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(styleStore.sheets) { sheet in
                        let isActive = sheet.id == styleStore.activeSheetId
                        let accent = GraphTheme.swiftUIColor(hex: sheet.accentHex)
                        let nodeCount = validNoteIds.map { styleStore.validNodeCount(forSheet: sheet.id, among: $0) } ?? sheet.nodeIds.count
                        Group {
                            if renamingSheetId == sheet.id {
                                TextField("Sheet name", text: $renameDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .frame(width: 96)
                                    .onSubmit {
                                        styleStore.renameSheet(id: sheet.id, title: renameDraft)
                                        renamingSheetId = nil
                                    }
                            } else {
                                Button {
                                    onSelectSheet(sheet)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: sheet.icon.isEmpty ? "rectangle.3.group" : sheet.icon)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(accent)
                                        Text(sheet.title)
                                            .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                                            .foregroundStyle(isActive ? palette.primaryText : palette.secondaryText)
                                            .lineLimit(1)
                                        Text("\(nodeCount)")
                                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                            .lineLimit(1)
                                            .fixedSize()
                                            .foregroundStyle(isActive ? accent : palette.tertiaryText)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(isActive ? accent.opacity(0.14) : palette.chipFill))
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .fill(isActive ? palette.cardFill : Color.clear)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .strokeBorder(isActive ? accent.opacity(0.6) : Color.clear, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .contextMenu {
                            Button("Rename Map") {
                                renamingSheetId = sheet.id
                                renameDraft = sheet.title
                            }
                            Button("Duplicate Map") {
                                styleStore.duplicateSheet(id: sheet.id)
                            }
                            if styleStore.sheets.count > 1 {
                                Divider()
                                Button("Delete Map", role: .destructive) {
                                    styleStore.deleteSheet(id: sheet.id)
                                    onSelectSheet(styleStore.activeSheet)
                                }
                            }
                        }
                    }
                }
            }

            Button(action: onAddSheet) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 26, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.chipFill))
            }
            .buttonStyle(.plain)
            .help("Create New Blank Map")

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4.5)
        .background(palette.toolbarBackground)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.hudBorder).frame(height: 0.75)
        }
    }
}

// MARK: - 5. Xmind SVIP Multi-Select Floating Batch Styling & Alignment Bar

public enum XmindAlignAxis: String, Sendable {
    case alignLeft
    case alignCenterX
    case alignTop
    case distributeHorizontal
    case distributeVertical
}

struct XmindMultiSelectBatchBarView: View {
    let selectedIds: Set<UUID>
    let palette: DiagramCanvasPalette
    @ObservedObject var styleStore: XmindNodeStyleStore
    let onAlign: (XmindAlignAxis) -> Void
    let onClearSelection: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("\(selectedIds.count) Selected")
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor))

            // Quick Color Swatches
            HStack(spacing: 4) {
                ForEach(XmindColorTheme.customColorSwatches.prefix(6), id: \.hex) { swatch in
                    Button {
                        styleStore.batchSetColor(swatch.hex, for: selectedIds)
                    } label: {
                        Circle()
                            .fill(GraphTheme.swiftUIColor(hex: swatch.hex))
                            .frame(width: 15, height: 15)
                    }
                    .buttonStyle(.plain)
                    .help("Apply \(swatch.name) to \(selectedIds.count) topics")
                }
            }

            Divider().frame(height: 16)

            // Batch Shape Menu
            Menu {
                ForEach(XmindTopicShape.allCases) { sh in
                    Button { styleStore.batchSetShape(sh, for: selectedIds) } label: {
                        Label(sh.displayName, systemImage: sh.systemImage)
                    }
                }
                Divider()
                Button("Auto Shape") { styleStore.batchSetShape(nil, for: selectedIds) }
            } label: {
                Label("Shape", systemImage: "rectangle.roundedtop")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Batch Marker Menu
            Menu {
                ForEach(XmindTopicMarker.markers(in: .priority)) { m in
                    Button { styleStore.batchSetMarker(m, for: selectedIds) } label: {
                        Label(m.displayName, systemImage: m.systemImage)
                    }
                }
                Divider()
                ForEach(XmindTopicMarker.markers(in: .progress)) { m in
                    Button { styleStore.batchSetMarker(m, for: selectedIds) } label: {
                        Label(m.displayName, systemImage: m.systemImage)
                    }
                }
                Divider()
                Button("Clear Markers") { styleStore.batchSetMarker(nil, for: selectedIds) }
            } label: {
                Label("Marker", systemImage: "flag.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider().frame(height: 16)

            // Alignment & Distribution Tools
            HStack(spacing: 3) {
                alignBtn("align.horizontal.left", "Align Left") { onAlign(.alignLeft) }
                alignBtn("align.horizontal.center", "Align Center") { onAlign(.alignCenterX) }
                alignBtn("align.vertical.top", "Align Top") { onAlign(.alignTop) }
                alignBtn("arrow.left.and.right.square", "Distribute Horizontally") { onAlign(.distributeHorizontal) }
                alignBtn("arrow.up.and.down.square", "Distribute Vertically") { onAlign(.distributeVertical) }
            }

            Button(action: onClearSelection) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(palette.chipFill))
            }
            .buttonStyle(.plain)
            .help("Clear Multi-Selection (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(palette.hudBackground))
        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.1))
        .shadow(color: Color.black.opacity(palette.isDark ? 0.45 : 0.14), radius: 16, y: 4)
    }

    private func alignBtn(_ icon: String, _ tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.primaryText)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.chipFill))
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}
