import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Right-Edge Format & Cross-Link Inspector (`MindMapFormatInspectorPanel`)

public struct MindMapFormatInspectorPanel: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case map = "Map"
        case topic = "Topic"
        case links = "Links"
        public var id: String { rawValue }
    }

    @ObservedObject public var store: MindMapStudioStore
    public var availableNotes: [Note]
    public var accentColor: Color

    @State private var activeTab: Tab = .map
    @State private var newLabelDraft: String = ""

    public init(store: MindMapStudioStore, availableNotes: [Note] = [], accentColor: Color) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $activeTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(12)

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch activeTab {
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
        }
        .frame(width: 288)
        .background(MindMapStudioPalette.sidebarBackground)
    }

    // MARK: - 1. Map Tab (7 Structures, Themes, Connectors, Numbering & Export)

    @ViewBuilder
    private var mapInspectorContent: some View {
        let doc = store.activeDocument ?? MindMapDocument()

        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("STRUCTURE (7 LAYOUTS)")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(MindMapStructure.allCases) { st in
                    let isSelected = (doc.structure == st)
                    Button {
                        store.setStructure(st)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: st.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(st.displayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.primaryInk)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? accentColor.opacity(0.15) : MindMapStudioPalette.elevatedCardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("COLOR THEME")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(MindMapThemePreset.allPresets) { preset in
                    let isSelected = (doc.themeId == preset.id)
                    Button {
                        store.setTheme(preset.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 3) {
                                ForEach(preset.branchHexes.prefix(5), id: \.self) { hex in
                                    Circle()
                                        .fill(GraphTheme.swiftUIColor(hex: hex))
                                        .frame(width: 8, height: 8)
                                }
                            }
                            Text(preset.displayName)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(MindMapStudioPalette.primaryInk)
                                .lineLimit(1)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(isSelected ? accentColor : Color.clear, lineWidth: 1.4)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("BRANCHES & NUMBERING")

            HStack {
                Text("Connector")
                    .font(.system(size: 12.5))
                Spacer()
                Picker("", selection: Binding(
                    get: { doc.annotations.lineStyleRaw },
                    set: { val in store.mutateActiveDocument { $0.annotations.lineStyleRaw = val } }
                )) {
                    Text("Tapered").tag("tapered")
                    Text("Curved").tag("curved")
                    Text("Orthogonal").tag("orthogonal")
                    Text("Straight").tag("straight")
                }
                .frame(width: 135)
            }

            HStack {
                Text("Coloring")
                    .font(.system(size: 12.5))
                Spacer()
                Picker("", selection: Binding(
                    get: { doc.annotations.branchColorModeRaw },
                    set: { val in store.mutateActiveDocument { $0.annotations.branchColorModeRaw = val } }
                )) {
                    Text("Rainbow").tag("rainbow")
                    Text("Monochrome").tag("monochrome")
                }
                .frame(width: 135)
            }

            HStack {
                Text("Numbering")
                    .font(.system(size: 12.5))
                Spacer()
                Picker("", selection: Binding(
                    get: { doc.annotations.numberingStyleRaw },
                    set: { val in store.mutateActiveDocument { $0.annotations.numberingStyleRaw = val } }
                )) {
                    ForEach(XmindNumberingStyle.allCases) { st in
                        Text(st.displayName).tag(st.rawValue)
                    }
                }
                .frame(width: 135)
            }

            Toggle("Show Dot Grid", isOn: Binding(
                get: { doc.annotations.showDotGrid },
                set: { val in store.mutateActiveDocument { $0.annotations.showDotGrid = val } }
            ))
            .font(.system(size: 12.5))

            Toggle("Show Mini-Map Navigator", isOn: Binding(
                get: { doc.annotations.showMiniMap },
                set: { val in store.mutateActiveDocument { $0.annotations.showMiniMap = val } }
            ))
            .font(.system(size: 12.5))
        }

        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("INTEROP & EXPORT")
            ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                Button {
                    store.presentExportPanel(kind: kind)
                } label: {
                    HStack {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12))
                        Text(kind.title)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 2. Topic Tab (Shape, Color, Markers, Notes, Equations, Annotations)

    @ViewBuilder
    private var topicInspectorContent: some View {
        if let node = store.focusedNode {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("TOPIC SHAPE")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(MindMapNodeShape.allCases) { sh in
                        let selected = (node.resolvedShape ?? .roundedRect) == sh
                        Button {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) {
                                    draft.nodes[idx].resolvedShape = sh
                                }
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: sh.systemImage)
                                    .font(.system(size: 13))
                                Text(sh.displayName)
                                    .font(.system(size: 10.5))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selected ? accentColor.opacity(0.16) : MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionTitle("TOPIC COLOR")
                    Spacer()
                    if node.colorHex != nil {
                        Button("Auto") {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].colorHex = nil }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(accentColor)
                    }
                }
                HStack(spacing: 7) {
                    ForEach(MindMapStudioPalette.quickSwatchHexes, id: \.self) { hex in
                        Circle()
                            .fill(GraphTheme.swiftUIColor(hex: hex))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle().stroke(Color.primary, lineWidth: node.colorHex == hex ? 2 : 0)
                            )
                            .onTapGesture {
                                store.mutateActiveDocument { draft in
                                    if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].colorHex = hex }
                                }
                            }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionTitle("MARKERS")
                    Spacer()
                    if node.marker != nil {
                        Button("Clear") {
                            store.mutateActiveDocument { draft in
                                if let idx = draft.indexOfNode(id: node.id) { draft.nodes[idx].marker = nil }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(accentColor)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 5) {
                    ForEach(MindMapMarker.allCases) { m in
                        let active = (node.marker == m)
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
                                .padding(.vertical, 5)
                                .background(active ? GraphTheme.swiftUIColor(hex: m.badgeColorHex) : MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 5))
                                .foregroundStyle(active ? Color.white : MindMapStudioPalette.primaryInk)
                        }
                        .buttonStyle(.plain)
                        .help(m.displayName)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("TOPIC NOTES")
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
                .frame(height: 84)
                .padding(6)
                .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7))
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("LABELS & EQUATION")
                HStack(spacing: 6) {
                    TextField("Add #label…", text: $newLabelDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { addLabel(to: node.id) }
                    Button("Add") { addLabel(to: node.id) }
                        .controlSize(.small)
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
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MindMapStudioPalette.elevatedCardSurface, in: Capsule())
                            }
                        }
                    }
                }

                TextField("LaTeX Equation (e.g. E = mc^2)", text: Binding(
                    get: { node.equationLatex ?? "" },
                    set: { val in
                        store.mutateActiveDocument { draft in
                            if let idx = draft.indexOfNode(id: node.id) {
                                draft.nodes[idx].equationLatex = val.isEmpty ? nil : val
                            }
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("STRUCTURAL ANNOTATIONS")
                HStack(spacing: 6) {
                    Button("+ Boundary") { store.addBoundaryForSelection() }
                        .controlSize(.small)
                    Button("+ Summary") { store.addSummaryForFocused() }
                        .controlSize(.small)
                    Button("+ Link") { store.beginRelationshipLinking() }
                        .controlSize(.small)
                }
            }
        } else {
            Text("Select any topic to customize its shape, markers, notes, and equations.")
                .font(.system(size: 12.5))
                .foregroundStyle(MindMapStudioPalette.secondaryInk)
        }
    }

    // MARK: - 3. Links Tab (Cross-Space Note / Study / BlockPage Binding)

    @ViewBuilder
    private var linksInspectorContent: some View {
        let doc = store.activeDocument
        if let node = store.focusedNode {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("TOPIC ↔ NOTE FUSION")

                if let linkedNoteId = node.linkedNoteId {
                    let matchedTitle = availableNotes.first(where: { $0.id == linkedNoteId })?.title ?? "Bound Note"
                    HStack {
                        Image(systemName: "doc.text.fill")
                            .foregroundStyle(accentColor)
                        Text(matchedTitle.isEmpty ? "Untitled Note" : matchedTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button("Open") {
                            store.onNavigateToNote?(linkedNoteId)
                        }
                        .controlSize(.small)
                        Button("Unbind") {
                            store.unbindNote(from: node.id)
                        }
                        .controlSize(.small)
                    }
                    .padding(8)
                    .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 7))
                } else {
                    Button {
                        store.bindOrCreateNoteForFocusedNode()
                    } label: {
                        Label("Generate Note from This Topic", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accentColor)

                    if !availableNotes.isEmpty {
                        Menu {
                            ForEach(availableNotes.prefix(25)) { n in
                                Button(n.title.isEmpty ? "Untitled Note" : n.title) {
                                    store.bindExistingNote(n.id, to: node.id)
                                }
                            }
                        } label: {
                            Label("Bind to Existing Note…", systemImage: "link")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }

                if let exId = node.linkedStudyExcerptId {
                    Divider()
                    sectionTitle("MARGINNOTE STUDY SOURCE")
                    Button {
                        store.onNavigateToStudyExcerpt?(node.linkedStudyDocumentId ?? doc?.linkedStudyDocId, exId, node.sourcePageIndex)
                    } label: {
                        Label(
                            node.sourcePageIndex != nil ? "Jump to Source PDF (P.\(node.sourcePageIndex! + 1))" : "Jump to Study Excerpt",
                            systemImage: "book.pages"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Divider()
                sectionTitle("WHOLE WORKBOOK BRIDGE")
                Button {
                    store.exportActiveMindMapToNote()
                } label: {
                    Label("Compile Full Map to Rich Note", systemImage: "arrow.up.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if let d = doc {
                    Button {
                        let uri = "aexus://mindmap/\(d.id.uuidString)?node=\(node.id.uuidString)"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(uri, forType: .string)
                        store.showToast("Copied aexus:// deep link")
                    } label: {
                        Label("Copy Topic Deep Link (aexus://)", systemImage: "link.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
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
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(MindMapStudioPalette.tertiaryInk)
    }
}
