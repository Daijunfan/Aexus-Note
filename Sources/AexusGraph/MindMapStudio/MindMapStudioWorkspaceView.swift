import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Center Primary Workspace for Standalone XMind MindMap Studio (`.mindmapStudio`)

public struct MindMapStudioWorkspaceView: View {
    @ObservedObject public var store: MindMapStudioStore
    public var availableNotes: [Note]
    public var accentColor: Color
    public var accentHex: String

    @State private var isEditingDocTitle: Bool = false
    @State private var docTitleDraft: String = ""

    public init(
        store: MindMapStudioStore,
        availableNotes: [Note] = [],
        accentColor: Color = Color(red: 0.898, green: 0.663, blue: 0.0),
        accentHex: String = "#E5A900"
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if store.activeSubMode != .pitch {
                    topStudioToolbar
                    Divider().opacity(0.5)
                }

                if let relSourceId = store.relationshipSourceNodeId,
                   let srcNode = store.activeDocument?.node(id: relSourceId) {
                    relationshipLinkingBanner(sourceTitle: srcNode.displayTitle)
                }

                if store.isSearchBarVisible && store.activeSubMode != .pitch {
                    inlineSearchStrip
                    Divider().opacity(0.45)
                }

                HStack(spacing: 0) {
                    centerStageView
                        .coordinateSpace(name: "MindMapCanvasSpace")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if store.isFormatInspectorVisible && store.activeSubMode != .pitch {
                        Divider().opacity(0.5)
                        MindMapFormatInspectorPanel(
                            store: store,
                            availableNotes: availableNotes,
                            accentColor: accentColor
                        )
                    }
                }
            }

            if let toast = store.statusToastMessage {
                Text(toast)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(MindMapStudioPalette.primaryInk)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(MindMapStudioPalette.hairline, lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MindMapStudioPalette.editorPaperBackground)
        .background(
            ZStack {
                Button("") { store.toggleCollapseFocused() }
                    .keyboardShortcut("/", modifiers: [.command])
                Button("") { store.requestFitToScreen() }
                    .keyboardShortcut("0", modifiers: [.command])
                Button("") { store.zoomBy(factor: 1.18) }
                    .keyboardShortcut("=", modifiers: [.command])
                Button("") { store.zoomBy(factor: 0.85) }
                    .keyboardShortcut("-", modifiers: [.command])
            }
            .opacity(0)
            .allowsHitTesting(false)
        )
        .onAppear {
            store.bootstrapIfNeeded()
        }
    }

    // MARK: - Top Studio Toolbar

    private var topStudioToolbar: some View {
        let doc = store.activeDocument

        return HStack(spacing: 10) {
            // Document Title & Favorite Star
            HStack(spacing: 7) {
                Image(systemName: doc?.structure.systemImage ?? "arrow.triangle.branch")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accentColor)

                if isEditingDocTitle, let d = doc {
                    TextField("Mind Map Title", text: $docTitleDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 210)
                        .onSubmit {
                            store.renameDocument(id: d.id, newTitle: docTitleDraft)
                            isEditingDocTitle = false
                        }
                } else {
                    Text(doc?.title ?? "Mind Map")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                        .lineLimit(1)
                        .onTapGesture(count: 2) {
                            if let d = doc {
                                docTitleDraft = d.title
                                isEditingDocTitle = true
                            }
                        }
                }

                if let d = doc {
                    Button {
                        store.toggleFavorite(id: d.id)
                    } label: {
                        Image(systemName: d.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 12.5))
                            .foregroundStyle(d.isFavorite ? Color.orange : MindMapStudioPalette.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                    .help(d.isFavorite ? "Unfavorite" : "Favorite")
                }
            }

            Spacer(minLength: 8)

            // 4-Mode Switcher: Map | Outliner | Gantt | Pitch
            Picker("Mode", selection: $store.activeSubMode) {
                ForEach(MindMapStudioSubMode.allCases) { mode in
                    Label(mode.displayName, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 310)

            Spacer(minLength: 8)

            // Quick Topic & Annotation Actions
            HStack(spacing: 5) {
                toolbarIconButton("plus.rectangle.on.rectangle", tooltip: "Add Subtopic (Tab)") {
                    store.addChildToFocused()
                }
                toolbarIconButton("return", tooltip: "Add Sibling Topic (Return)") {
                    store.addSiblingToFocused()
                }
                toolbarIconButton("square.dashed", tooltip: "Add Boundary") {
                    store.addBoundaryForSelection()
                }
                toolbarIconButton("curlybraces", tooltip: "Add Curly-Brace Summary") {
                    store.addSummaryForFocused()
                }
                toolbarIconButton("point.topleft.down.curvedto.point.bottomright.up", tooltip: "Connect Relationship") {
                    store.beginRelationshipLinking()
                }

                Divider().frame(height: 16).padding(.horizontal, 2)

                // Structure Quick Menu
                Menu {
                    ForEach(MindMapStructure.allCases) { st in
                        Button {
                            store.setStructure(st)
                        } label: {
                            Label(st.displayName, systemImage: st.systemImage)
                        }
                    }
                } label: {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 26)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 30)
                .help("Switch XMind Structure (7 Layouts)")

                toolbarIconButton("arrow.uturn.backward", tooltip: "Undo", disabled: !store.canUndo) {
                    store.undo()
                }
                toolbarIconButton("arrow.uturn.forward", tooltip: "Redo", disabled: !store.canRedo) {
                    store.redo()
                }
                toolbarIconButton("magnifyingglass", tooltip: "Find Topic", isHighlighted: store.isSearchBarVisible) {
                    store.isSearchBarVisible.toggle()
                    if !store.isSearchBarVisible { store.searchQuery = "" }
                }

                Menu {
                    Section("Templates") {
                        ForEach(MindMapBuiltInTemplate.allCases) { tpl in
                            Button(tpl.title) { _ = store.createFromTemplate(tpl) }
                        }
                    }
                    Section("Import & Export") {
                        Button("Import (.xmind / .opml / .md)…") { store.presentImportPanel() }
                        ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                            Button("Export \(kind.title)…") { store.presentExportPanel(kind: kind) }
                        }
                        Button("Send Full Map to Apple Notes") { store.exportActiveMindMapToNote() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 28, height: 26)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 30)

                toolbarIconButton(
                    "sidebar.right",
                    tooltip: "Toggle Format Inspector",
                    isHighlighted: store.isFormatInspectorVisible
                ) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.isFormatInspectorVisible.toggle()
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(MindMapStudioPalette.toolbarSurface)
    }

    private func toolbarIconButton(
        _ symbol: String,
        tooltip: String,
        isHighlighted: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: isHighlighted ? .semibold : .medium))
                .foregroundStyle(isHighlighted ? accentColor : MindMapStudioPalette.primaryInk)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHighlighted ? accentColor.opacity(0.15) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.38 : 1.0)
        .help(tooltip)
    }

    private func relationshipLinkingBanner(sourceTitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                .foregroundStyle(Color.orange)
            Text("Click any target topic to connect a Relationship from “\(sourceTitle)”")
                .font(.system(size: 12.5, weight: .medium))
            Spacer()
            Button("Cancel") {
                store.relationshipSourceNodeId = nil
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.12))
    }

    private var inlineSearchStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(MindMapStudioPalette.tertiaryInk)

            TextField("Search topics, notes, quotes, or #labels in this mind map…", text: $store.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))

            if !store.searchQuery.isEmpty {
                Text("\(store.searchMatchingNodeIds.count) matches")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(accentColor)
            }

            Button {
                store.searchQuery = ""
                store.isSearchBarVisible = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(MindMapStudioPalette.tertiaryInk)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(MindMapStudioPalette.toolbarSurface)
    }

    // MARK: - Center Mode Router

    @ViewBuilder
    private var centerStageView: some View {
        switch store.activeSubMode {
        case .map:
            MindMapCanvasView(store: store, accentColor: accentColor)
        case .outliner:
            MindMapStudioOutlinerView(store: store, accentColor: accentColor)
        case .gantt:
            MindMapStudioGanttView(store: store, accentColor: accentColor)
        case .pitch:
            MindMapStudioPitchView(store: store, accentColor: accentColor)
        }
    }
}
