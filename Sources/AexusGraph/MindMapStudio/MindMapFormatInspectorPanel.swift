import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Right-Edge Format & Cross-Link Inspector (`MindMapFormatInspectorPanel`)

public struct MindMapFormatInspectorPanel: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case map = "画布"
        case topic = "主题"
        case links = "笔记"
        public var id: String { rawValue }

        public var localizedTitle: String {
            switch self {
            case .map: return L10n.t("画布", "Canvas")
            case .topic: return L10n.t("主题", "Topic")
            case .links: return L10n.t("笔记", "Notes")
            }
        }

        public var icon: String {
            switch self {
            case .map: return "slider.horizontal.3"
            case .topic: return "paintbrush"
            case .links: return "link"
            }
        }
    }

    @ObservedObject public var store: MindMapStudioStore
    public var availableNotes: [Note]
    public var crossLinks: [ResolvedCrossLinkSummary]
    public var onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)?
    public var accentColor: Color

    @Namespace private var inspectorTabNamespace
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var hoveredTab: Tab? = nil
    @State private var hoveredStructure: MindMapStructure? = nil
    @State private var hoveredThemeId: String? = nil
    @State private var hoveredShape: MindMapNodeShape? = nil
    @State private var hoveredMarker: MindMapMarker? = nil
    @State private var hoveredSwatchHex: String? = nil
    @State private var hoveredActionKey: String? = nil
    @State private var newLabelDraft: String = ""
    @State private var isNotePickerPresented = false
    @State private var noteSearch = ""

    public init(
        store: MindMapStudioStore,
        availableNotes: [Note] = [],
        crossLinks: [ResolvedCrossLinkSummary] = [],
        onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)? = nil,
        accentColor: Color
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.crossLinks = crossLinks
        self.onOpenCrossLink = onOpenCrossLink
        self.accentColor = accentColor
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            inspectorHeaderBar

            Rectangle()
                .fill(MindMapStudioPalette.hairline)
                .frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch store.inspectorTab {
                    case .map:
                        mapInspectorContent
                    case .topic:
                        topicInspectorContent
                    case .links:
                        linksInspectorContent
                    }
                }
                .padding(14)
            }
            if store.inspectorTab == .links && store.activeDocument != nil {
                Rectangle()
                    .fill(MindMapStudioPalette.hairline)
                    .frame(height: 0.5)
                inspectorActionCardButton(
                    key: "compile_map_note",
                    title: L10n.t("从整张导图生成笔记", "Compile Mind Map to Note"),
                    systemImage: "doc.badge.plus"
                ) {
                    store.exportActiveMindMapToNote()
                }
                .accessibilityLabel(L10n.t("从整张导图生成笔记", "Compile Mind Map to Note"))
                .padding(12)
            }
        }
        .frame(width: 286)
        .background(MindMapStudioPalette.sidebarBackground)
    }

    private var inspectorHeaderBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tab in
                    let isSelected = (store.inspectorTab == tab)
                    let isHovered = (hoveredTab == tab)
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            store.inspectorTab = tab
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            Text(tab.localizedTitle)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(
                            isSelected
                                ? accentColor
                                : (isHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(MindMapStudioPalette.activeSegmentSurface)
                                    .shadow(color: Color.black.opacity(0.05), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "inspectorActiveTab", in: inspectorTabNamespace)
                            } else if isHovered {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(MindMapStudioPalette.hoverSurface)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
                    }
                    .mindMapPointingHand()
                    .help(L10n.t("切换至\(tab.localizedTitle)属性面板", "Switch to \(tab.localizedTitle) inspector"))
                }
            }
            .padding(2.5)
            .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))

            MindMapToolbarIconButton(
                systemImage: "xmark",
                tooltip: L10n.t("收起格式检查器", "Close Format Inspector"),
                accentColor: accentColor,
                size: CGSize(width: 24, height: 24),
                iconSize: 10.5,
                cornerRadius: 6
            ) {
                withAnimation(MindMapStudioMotion.panelSpring) {
                    store.isFormatInspectorVisible = false
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - 1. Map Tab (7 Structures, Themes, Connectors, Numbering & Export)

    @ViewBuilder
    private var mapInspectorContent: some View {
        let doc = store.activeDocument ?? MindMapDocument()

        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L10n.t("结构布局 (7 种)", "Structures (7)"))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(MindMapStructure.allCases) { st in
                    let isSelected = (doc.structure == st)
                    let isHovered = (hoveredStructure == st)
                    Button {
                        withAnimation(MindMapStudioMotion.panelSpring) {
                            store.setStructure(st)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: st.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(st.localizedName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.primaryInk)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isSelected
                                        ? accentColor.opacity(0.15)
                                        : (isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(isSelected ? accentColor.opacity(0.48) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .animation(MindMapStudioMotion.microHover, value: isHovered)
                    .onHover { inside in hoveredStructure = inside ? st : (hoveredStructure == st ? nil : hoveredStructure) }
                    .mindMapPointingHand()
                    .help(st.localizedDescription)
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L10n.t("精选配色主题", "Color Themes"))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(MindMapThemePreset.allPresets) { preset in
                    let isSelected = (doc.themeId == preset.id)
                    let isHovered = (hoveredThemeId == preset.id)
                    Button {
                        withAnimation(MindMapStudioMotion.snappySpring) {
                            store.setTheme(preset.id)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 3.5) {
                                ForEach(preset.branchHexes.prefix(5), id: \.self) { hex in
                                    Circle()
                                        .fill(GraphTheme.swiftUIColor(hex: hex))
                                        .frame(width: 8, height: 8)
                                }
                            }
                            Text(preset.localizedDisplayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(MindMapStudioPalette.primaryInk)
                                .lineLimit(1)
                        }
                        .padding(8.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(isSelected ? accentColor : Color.clear, lineWidth: 1.4)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .animation(MindMapStudioMotion.microHover, value: isHovered)
                    .onHover { inside in hoveredThemeId = inside ? preset.id : (hoveredThemeId == preset.id ? nil : hoveredThemeId) }
                    .mindMapPointingHand()
                    .help(L10n.t("套用「\(preset.localizedDisplayName)」配色方案", "Apply \"\(preset.localizedDisplayName)\" theme"))
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(L10n.t("连线与大纲编号", "Branches & Numbering"))

            inspectorMenuRow(
                label: L10n.t("分支线型", "Line Style"),
                currentTitle: connectorLabel(doc.annotations.lineStyleRaw)
            ) {
                Button(L10n.t("渐细曲线", "Tapered")) { store.mutateActiveDocument { $0.annotations.lineStyleRaw = "tapered" } }
                    .buttonStyle(.plain)
                Button(L10n.t("平滑曲线", "Curved")) { store.mutateActiveDocument { $0.annotations.lineStyleRaw = "curved" } }
                    .buttonStyle(.plain)
                Button(L10n.t("圆角折线", "Orthogonal")) { store.mutateActiveDocument { $0.annotations.lineStyleRaw = "orthogonal" } }
                    .buttonStyle(.plain)
                Button(L10n.t("极简直线", "Straight")) { store.mutateActiveDocument { $0.annotations.lineStyleRaw = "straight" } }
                    .buttonStyle(.plain)
            }

            inspectorMenuRow(
                label: L10n.t("分支色彩", "Branch Colors"),
                currentTitle: doc.annotations.branchColorModeRaw == "monochrome" ? L10n.t("单色克制", "Monochrome") : L10n.t("多彩分支", "Rainbow")
            ) {
                Button(L10n.t("多彩分支", "Rainbow")) { store.mutateActiveDocument { $0.annotations.branchColorModeRaw = "rainbow" } }
                    .buttonStyle(.plain)
                Button(L10n.t("单色克制", "Monochrome")) { store.mutateActiveDocument { $0.annotations.branchColorModeRaw = "monochrome" } }
                    .buttonStyle(.plain)
            }

            inspectorMenuRow(
                label: L10n.t("自动编号", "Numbering"),
                currentTitle: (XmindNumberingStyle(rawValue: doc.annotations.numberingStyleRaw) ?? .none).displayName
            ) {
                ForEach(XmindNumberingStyle.allCases) { st in
                    Button(st.displayName) {
                        store.mutateActiveDocument { $0.annotations.numberingStyleRaw = st.rawValue }
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle(L10n.t("显示画布点阵网格", "Show Canvas Dot Grid"), isOn: Binding(
                get: { doc.annotations.showDotGrid },
                set: { val in store.mutateActiveDocument { $0.annotations.showDotGrid = val } }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12.5))

            Toggle(L10n.t("显示右下角小地图", "Show Minimap"), isOn: Binding(
                get: { store.isMiniMapVisible },
                set: { val in
                    withAnimation(MindMapStudioMotion.snappySpring) {
                        store.isMiniMapVisible = val
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 12.5))
        }

        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(L10n.t("导出与互操作", "Export & Interop"))
            ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                inspectorActionCardButton(
                    key: "export_\(kind.id)",
                    title: kind.title,
                    systemImage: "square.and.arrow.up"
                ) {
                    store.presentExportPanel(kind: kind)
                }
            }
        }
    }

    // MARK: - 2. Topic Tab (Shape, Color, Markers, Notes, Equations, Annotations)

    @ViewBuilder
    private var topicInspectorContent: some View {
        if let node = store.focusedNode {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle(L10n.t("主题边框造型", "Topic Shape"))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(MindMapNodeShape.allCases) { sh in
                        let selected = (node.resolvedShape ?? .roundedRect) == sh
                        let isHovered = (hoveredShape == sh)
                        Button {
                            withAnimation(MindMapStudioMotion.snappySpring) {
                                store.mutateActiveDocument { draft in
                                    if let idx = draft.indexOfNode(id: node.id) {
                                        draft.nodes[idx].resolvedShape = sh
                                    }
                                }
                            }
                        } label: {
                            VStack(spacing: 3.5) {
                                Image(systemName: sh.systemImage)
                                    .font(.system(size: 13))
                                Text(sh.localizedName)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                            }
                            .foregroundStyle(selected ? accentColor : MindMapStudioPalette.primaryInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                selected
                                    ? accentColor.opacity(0.16)
                                    : (isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface),
                                in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                    .stroke(selected ? accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hoveredShape = inside ? sh : (hoveredShape == sh ? nil : hoveredShape) }
                        .mindMapPointingHand()
                        .help(L10n.t("设为 \(sh.localizedName) 节点形状", "Set shape to \(sh.localizedName)"))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionTitle(L10n.t("主题语义色", "Topic Color"))
                    Spacer()
                    if node.colorHex != nil {
                        Button {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].colorHex = nil }
                            }
                        } label: {
                            Text(L10n.t("恢复自动", "Auto"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                        .mindMapPointingHand()
                        .help(L10n.t("跟随分支自动配色", "Reset to automatic branch color"))
                    }
                }
                HStack(spacing: 7) {
                    ForEach(MindMapStudioPalette.quickSwatchHexes, id: \.self) { hex in
                        let isSelected = (node.colorHex == hex)
                        let isHovered = (hoveredSwatchHex == hex)
                        Button {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].colorHex = hex }
                            }
                        } label: {
                            Circle()
                                .fill(GraphTheme.swiftUIColor(hex: hex))
                                .frame(width: 21, height: 21)
                                .overlay(
                                    Circle().stroke(Color.primary, lineWidth: isSelected ? 2 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                        .animation(MindMapStudioMotion.microHover, value: isHovered)
                        .onHover { inside in hoveredSwatchHex = inside ? hex : (hoveredSwatchHex == hex ? nil : hoveredSwatchHex) }
                        .mindMapPointingHand()
                        .help(L10n.t("设置节点色值 \(hex)", "Set topic color \(hex)"))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionTitle(L10n.t("优先级与进度标记", "Markers & Progress"))
                    Spacer()
                    if node.marker != nil {
                        Button {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].marker = nil }
                            }
                        } label: {
                            Text(L10n.t("清除", "Clear"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                        .mindMapPointingHand()
                        .help(L10n.t("移除标记徽章", "Remove marker"))
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 5) {
                    ForEach(MindMapMarker.allCases) { m in
                        let active = (node.marker == m)
                        let isHovered = (hoveredMarker == m)
                        Button {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) {
                                    draft.nodes[idx].marker = active ? nil : m
                                }
                            }
                        } label: {
                            Text(m.shortBadgeText)
                                .font(.system(size: 10.5, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    active
                                        ? GraphTheme.swiftUIColor(hex: m.badgeColorHex)
                                        : (isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .foregroundStyle(active ? Color.white : MindMapStudioPalette.primaryInk)
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hoveredMarker = inside ? m : (hoveredMarker == m ? nil : hoveredMarker) }
                        .mindMapPointingHand()
                        .help(m.localizedName)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(L10n.t("主题详细备注", "Topic Notes"))
                TextEditor(text: Binding(
                    get: { node.noteText },
                    set: { text in
                        store.mutateActiveDocument { draft in
                            if let idx = draft.indexOfNode(id: node.id) {
                                draft.nodes[idx].noteText = text
                            }
                        }
                    }
                ))
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .frame(height: 82)
                .padding(8)
                .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .strokeBorder(MindMapStudioPalette.hairline, lineWidth: 0.7)
                )
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionTitle(L10n.t("标签与数学公式", "Labels & Equations"))
                HStack(spacing: 6) {
                    TextField(L10n.t("输入 #标签 回车添加…", "Add #label and press Return…"), text: $newLabelDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .onSubmit { addLabel(to: node.id) }

                    Button {
                        addLabel(to: node.id)
                    } label: {
                        Text(L10n.t("添加", "Add"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("添加主题标签", "Add topic label"))
                }

                if !node.labels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(node.labels, id: \.self) { lb in
                                HStack(spacing: 3) {
                                    Text("#\(lb)").font(.system(size: 11))
                                    Button {
                                        store.mutateActiveDocument { draft in
                                            if let idx = draft.indexOfNode(id: node.id) {
                                                draft.nodes[idx].labels.removeAll { $0 == lb }
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                    .mindMapPointingHand()
                                    .help(L10n.t("移除标签 #\(lb)", "Remove label #\(lb)"))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(MindMapStudioPalette.elevatedCardSurface, in: Capsule())
                            }
                        }
                    }
                }

                TextField(L10n.t("LaTeX 公式（如 E = mc^2）", "LaTeX Equation (e.g. E = mc^2)"), text: Binding(
                    get: { node.equationLatex ?? "" },
                    set: { val in
                        store.mutateActiveDocument { draft in
                            if let idx = draft.indexOfNode(id: node.id) {
                                draft.nodes[idx].equationLatex = val.isEmpty ? nil : val
                            }
                        }
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle(L10n.t("结构批注", "Annotations"))
                HStack(spacing: 6) {
                    compactChipButton(key: "ann_b", title: L10n.t("+ 外框", "+ Boundary"), icon: "square.dashed") {
                        store.addBoundaryForSelection()
                    }
                    compactChipButton(key: "ann_s", title: L10n.t("+ 概要", "+ Summary"), icon: "curlybraces") {
                        store.addSummaryForFocused()
                    }
                    compactChipButton(key: "ann_r", title: L10n.t("+ 关联", "+ Link"), icon: "point.topleft.down.curvedto.point.bottomright.up") {
                        store.beginRelationshipLinking()
                    }
                }
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "cursorarrow.click")
                    .font(.system(size: 22))
                    .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                Text(L10n.t("在画布上点选任意主题，即可定制边框形状、颜色标记、备注与数学公式。", "Select any topic on the canvas to customize its shape, color, markers, notes, and equations."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        }
    }

    // MARK: - 3. Links Tab (Cross-Space Note / Reader / BlockPage / Node Flow Binding)

    @ViewBuilder
    private var linksInspectorContent: some View {
        let doc = store.activeDocument
        if let node = store.focusedNode {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(L10n.t("关联笔记", "Linked Note"))

                if let linkedNoteId = node.linkedNoteId {
                    let matchedTitle = availableNotes.first(where: { $0.id == linkedNoteId })?.title ?? L10n.t("已绑定笔记", "Bound Note")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 7) {
                            Image(systemName: "doc.text.fill")
                                .foregroundStyle(accentColor)
                            Text(matchedTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : matchedTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                        }
                        HStack(spacing: 6) {
                            compactChipButton(key: "open_note", title: L10n.t("打开笔记", "Open Note"), icon: "arrow.up.right.square") {
                                store.onNavigateToNote?(linkedNoteId)
                            }
                            compactChipButton(key: "unbind_note", title: L10n.t("解除关联", "Unbind"), icon: "link.badge.plus") {
                                store.unbindNote(from: node.id)
                            }
                        }
                    }
                    .padding(10)
                    .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                } else {
                    inspectorActionCardButton(
                        key: "gen_note",
                        title: L10n.t("新建并关联笔记", "Create & Link Note"),
                        systemImage: "doc.badge.plus",
                        isProminent: true
                    ) {
                        store.bindOrCreateNoteForFocusedNode()
                    }

                }

                if !availableNotes.isEmpty {
                    inspectorActionCardButton(
                        key: "choose_note",
                        title: node.linkedNoteId == nil ? L10n.t("关联现有笔记…", "Link Existing Note…") : L10n.t("更换笔记…", "Change Linked Note…"),
                        systemImage: "link"
                    ) {
                        noteSearch = ""
                        isNotePickerPresented = true
                    }
                    .popover(isPresented: $isNotePickerPresented, arrowEdge: .leading) {
                        VStack(alignment: .leading, spacing: 8) {
                            TextField(L10n.t("搜索笔记", "Search notes"), text: $noteSearch)
                                .textFieldStyle(.roundedBorder)
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 2) {
                                    ForEach(availableNotes.filter {
                                        noteSearch.isEmpty
                                            || $0.title.localizedCaseInsensitiveContains(noteSearch)
                                            || $0.snippet.localizedCaseInsensitiveContains(noteSearch)
                                    }) { note in
                                        Button {
                                            store.bindExistingNote(note.id, to: node.id)
                                            isNotePickerPresented = false
                                        } label: {
                                            Label(note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title, systemImage: "doc.text")
                                                .lineLimit(1)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(6)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .aexusInteractiveHover(cornerRadius: 5, accentColor: accentColor)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(width: 265, height: 270)
                    }
                }

                if let exId = node.linkedStudyExcerptId {
                    Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5).padding(.vertical, 2)
                    sectionTitle(L10n.t("精读文献溯源", "Reader Source"))
                    let pageLabel = node.sourcePageIndex.map { L10n.t("定位至原文第 \($0 + 1) 页", "Jump to Source Page \($0 + 1)") } ?? L10n.t("定位至精读摘录", "Jump to Reader Excerpt")
                    inspectorActionCardButton(
                        key: "jump_study",
                        title: pageLabel,
                        systemImage: "book.pages"
                    ) {
                        store.onNavigateToStudyExcerpt?(node.linkedStudyDocumentId ?? doc?.linkedStudyDocId, exId, node.sourcePageIndex)
                    }
                }

                if let d = doc {
                    inspectorActionCardButton(
                        key: "copy_uri",
                        title: L10n.t("复制主题深链接 (aexus://)", "Copy Topic Deep Link (aexus://)"),
                        systemImage: "link.badge.plus"
                    ) {
                        let uri = "aexus://mindmap/\(d.id.uuidString)?node=\(node.id.uuidString)"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(uri, forType: .string)
                        store.showToast(L10n.t("已复制 aexus:// 跨工作台深链接", "Copied aexus:// deep link"))
                    }
                }

                if !crossLinks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("关联实体 (\(crossLinks.count))", "Connected Entities (\(crossLinks.count))"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                            .padding(.top, 4)

                        ForEach(crossLinks) { item in
                            Button {
                                onOpenCrossLink?(item)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: item.iconName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(accentColor)
                                        .frame(width: 16)
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .mindMapPointingHand()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Reusable Clean Inspector Rows & Buttons

    private func inspectorMenuRow<MenuItems: View>(
        label: String,
        currentTitle: String,
        @ViewBuilder items: () -> MenuItems
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(MindMapStudioPalette.secondaryInk)
            Spacer()
            Menu {
                items()
            } label: {
                HStack(spacing: 5) {
                    Text(currentTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                }
                .foregroundStyle(MindMapStudioPalette.primaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .mindMapPointingHand()
        }
    }

    private func inspectorActionCardButton(
        key: String,
        title: String,
        systemImage: String,
        isProminent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = (hoveredActionKey == key)
        return Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: isProminent ? .semibold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isProminent ? accentColor : MindMapStudioPalette.primaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isProminent
                            ? accentColor.opacity(isHovered ? 0.22 : 0.15)
                            : (isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isProminent ? accentColor.opacity(0.38) : (isHovered ? MindMapStudioPalette.hairline : Color.clear),
                        lineWidth: 0.85
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .onHover { inside in hoveredActionKey = inside ? key : (hoveredActionKey == key ? nil : hoveredActionKey) }
        .mindMapPointingHand()
        .help(title)
    }

    private func compactChipButton(
        key: String,
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = (hoveredActionKey == key)
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isHovered ? accentColor : MindMapStudioPalette.primaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5.5)
            .background(
                isHovered ? accentColor.opacity(0.14) : MindMapStudioPalette.elevatedCardSurface,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .onHover { inside in hoveredActionKey = inside ? key : (hoveredActionKey == key ? nil : hoveredActionKey) }
        .mindMapPointingHand()
        .help(title)
    }

    private func connectorLabel(_ raw: String) -> String {
        switch raw {
        case "curved": return L10n.t("平滑曲线", "Curved")
        case "orthogonal": return L10n.t("圆角折线", "Orthogonal")
        case "straight": return L10n.t("极简直线", "Straight")
        default: return L10n.t("渐细曲线", "Tapered")
        }
    }

    private func addLabel(to nodeId: UUID) {
        let clean = newLabelDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !clean.isEmpty else { return }
        newLabelDraft = ""
        store.mutateActiveDocument { draft in
            if let idx = draft.indexOfNode(id: nodeId), !draft.nodes[idx].labels.contains(clean) {
                draft.nodes[idx].labels.append(clean)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(MindMapStudioPalette.tertiaryInk)
    }
}
