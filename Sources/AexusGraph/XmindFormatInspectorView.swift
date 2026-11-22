import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - Xmind Right-Edge Sliding Format Inspector (Map | Topic Dual-Tab Pro Studio)

/// Lightweight immutable snapshot of the currently focused topic passed to the Format Inspector
/// so 120Hz node dragging on the canvas NEVER forces the inspector to re-render!
struct XmindFocusedTopicSnapshot: Equatable {
    let id: UUID
    let title: String
    let accentHex: String
    let hasChildren: Bool
    let isCollapsed: Bool
    let canMoveEarlier: Bool
    let canMoveLater: Bool
}

/// Native macOS Xmind Pro Format Inspector sliding gracefully from the right edge of the canvas.
/// Features Xmind's iconic `Map | Topic` tabs:
/// - **Map**: 10-structure visual grid, 8 live miniature mind-map themes, topic/branch/line styles, canvas toggles & Export (PNG 2x / PDF / SVG / Markdown).
/// - **Topic**: 6 topic shapes, 8 custom color swatches, 18 categorized markers (Priority, Progress, Symbols), Boundary, Summary, Relationship & Sibling Reorder!
struct XmindFormatInspectorView: View {
    enum InspectorTab: String, CaseIterable, Identifiable {
        case map
        case topic

        var id: String { rawValue }
        var displayName: String { self == .map ? "Map" : "Topic" }
    }

    let folders: [Folder]
    let palette: DiagramCanvasPalette
    let focusedTopic: XmindFocusedTopicSnapshot?
    @ObservedObject var styleStore: XmindNodeStyleStore
    @Binding var activeTab: InspectorTab
    @Binding var flowDirectionRaw: String
    @Binding var xmindThemeRaw: String
    @Binding var nodeVisualStyleRaw: String
    @Binding var branchColorModeRaw: String
    @Binding var lineStyleRaw: String
    @Binding var fontFamilyRaw: String
    @Binding var numberingStyleRaw: String
    @Binding var branchWeightRaw: String
    @Binding var handDrawnStyle: Bool
    @Binding var exportScale: Double
    @Binding var exportTransparentPNG: Bool
    @Binding var showDotGrid: Bool
    @Binding var showMiniMap: Bool
    @Binding var isLocalScope: Bool
    @Binding var localDepth: Int
    @Binding var folderFilterId: UUID?
    @Binding var includeSharedTagEdges: Bool
    @Binding var snapToGrid: Bool
    let onStartRelationship: (UUID) -> Void
    let onReorderSibling: (UUID, Int) -> Void
    let onToggleCollapse: (UUID) -> Void
    let onDrillDownBranch: (UUID) -> Void
    let onSaveSnapshot: (String) -> Void
    let onRestoreSnapshot: (XmindSavedMapSnapshot) -> Void
    let onExport: (XmindExportFormat) -> Void
    let onImportWorkbook: (() -> Void)?
    let onClose: () -> Void

    @State private var boundaryTitleDraft: String = ""
    @State private var summaryTitleDraft: String = ""
    @State private var calloutTextDraft: String = ""
    @State private var newLabelDraft: String = ""
    @State private var equationDraft: String = ""
    @State private var assigneeDraft: String = ""
    @State private var hyperlinkDraft: String = ""
    @State private var snapshotNameDraft: String = ""

    private var activeDirection: DiagramFlowDirection {
        DiagramFlowDirection(rawValue: flowDirectionRaw) ?? .mindMap
    }

    private var activeTheme: XmindColorTheme {
        XmindColorTheme(rawValue: xmindThemeRaw) ?? .rainbow
    }

    private var activeNodeStyle: XmindNodeVisualStyle {
        XmindNodeVisualStyle(rawValue: nodeVisualStyleRaw) ?? .topic
    }

    private var activeBranchMode: XmindBranchColorMode {
        XmindBranchColorMode(rawValue: branchColorModeRaw) ?? .rainbow
    }

    private var activeLineStyle: XmindLineStyle {
        XmindLineStyle(rawValue: lineStyleRaw) ?? .automatic
    }

    private var activeFontFamily: XmindFontFamily {
        XmindFontFamily(rawValue: fontFamilyRaw) ?? .system
    }

    private var activeNumberingStyle: XmindNumberingStyle {
        XmindNumberingStyle(rawValue: numberingStyleRaw) ?? .none
    }

    private var activeBranchWeight: XmindBranchWeight {
        XmindBranchWeight(rawValue: branchWeightRaw) ?? .regular
    }

    var body: some View {
        VStack(spacing: 0) {
            // Inspector Header + Undo/Redo + Close
            HStack(spacing: 8) {
                Text("Format")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.primaryText)

                Spacer()

                HStack(spacing: 3) {
                    Button {
                        styleStore.undo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(styleStore.canUndo ? palette.primaryText : palette.tertiaryText.opacity(0.45))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(!styleStore.canUndo)
                    .help("Undo Style / Annotation (⌘Z)")

                    Button {
                        styleStore.redo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(styleStore.canRedo ? palette.primaryText : palette.tertiaryText.opacity(0.45))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .disabled(!styleStore.canRedo)
                    .help("Redo Style / Annotation (⇧⌘Z)")

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)
                    .help("Close Format Inspector")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 9)

            // Signature Xmind Dual Segmented Tabs: Map | Topic
            HStack(spacing: 2) {
                ForEach(InspectorTab.allCases) { tab in
                    let selected = activeTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab == .map ? "map" : "target")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(tab.displayName)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? palette.cardFill : Color.clear)
                                .shadow(color: selected ? Color.black.opacity(palette.isDark ? 0.25 : 0.08) : .clear, radius: 1.5, y: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.chipFill))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Rectangle()
                .fill(palette.hudBorder)
                .frame(height: 0.75)

            ScrollView(.vertical, showsIndicators: false) {
                if activeTab == .map {
                    VStack(alignment: .leading, spacing: 16) {
                        structureGridSection
                        sectionDivider
                        themeGallerySection
                        sectionDivider
                        appearanceSection
                        sectionDivider
                        canvasFiltersSection
                        sectionDivider
                        snapshotsSection
                        sectionDivider
                        exportSection
                    }
                    .padding(14)
                } else {
                    topicTabContent
                        .padding(14)
                }
            }
        }
        .frame(width: 284)
        .background(palette.toolbarBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(palette.hudBorder)
                .frame(width: 0.75)
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.35 : 0.08), radius: 14, x: -4, y: 0)
        .onChange(of: focusedTopic?.id) { _, newId in
            syncAnnotationDrafts(for: newId)
        }
        .onAppear {
            syncAnnotationDrafts(for: focusedTopic?.id)
        }
    }

    private func syncAnnotationDrafts(for nodeId: UUID?) {
        guard let nodeId else {
            boundaryTitleDraft = ""
            summaryTitleDraft = ""
            calloutTextDraft = ""
            newLabelDraft = ""
            equationDraft = ""
            assigneeDraft = ""
            hyperlinkDraft = ""
            return
        }
        let sid = styleStore.activeSheetId
        boundaryTitleDraft = styleStore.boundary(for: nodeId, inSheet: sid)?.title ?? ""
        summaryTitleDraft = styleStore.summary(for: nodeId, inSheet: sid)?.title ?? ""
        calloutTextDraft = styleStore.callout(for: nodeId, inSheet: sid)?.text ?? ""
        equationDraft = styleStore.equation(for: nodeId) ?? ""
        assigneeDraft = styleStore.task(for: nodeId)?.assignee ?? ""
        hyperlinkDraft = styleStore.hyperlinkByNodeId[nodeId] ?? ""
        newLabelDraft = ""
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(palette.hudBorder)
            .frame(height: 0.75)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(palette.tertiaryText)
    }

    // MARK: - MAP TAB: 1. 10-Structure Visual Picker Grid

    private var structureGridSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("STRUCTURE")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(DiagramFlowDirection.allCases) { dir in
                    let isSelected = activeDirection == dir
                    Button {
                        flowDirectionRaw = dir.rawValue
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: dir.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.accentColor : palette.secondaryText)
                                .frame(width: 16)
                            Text(dir.compactMenuLabel)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - MAP TAB: 2. Miniature Mind-Map Color Theme Gallery

    private var themeGallerySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("COLOR THEME")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(XmindColorTheme.allCases) { themeOption in
                    let isActive = activeTheme == themeOption
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            xmindThemeRaw = themeOption.rawValue
                        }
                    } label: {
                        VStack(spacing: 5) {
                            MiniMindMapThemeThumbnail(theme: themeOption)
                                .frame(height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Text(themeOption.displayName)
                                .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(isActive ? palette.primaryText : palette.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isActive ? Color.accentColor.opacity(palette.isDark ? 0.18 : 0.10) : palette.chipFill.opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    isActive ? Color.accentColor : palette.hudBorder,
                                    lineWidth: isActive ? 1.8 : 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - MAP TAB: 3. Topic Style, Branch Colors & Connector Line Style

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("TOPIC STYLE")
                HStack(spacing: 6) {
                    ForEach(XmindNodeVisualStyle.allCases) { style in
                        let selected = activeNodeStyle == style
                        Button {
                            nodeVisualStyleRaw = style.rawValue
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: style == .topic ? "sparkle" : "rectangle.text.magnifyingglass")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(style.displayName)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("BRANCH COLOR")
                HStack(spacing: 5) {
                    ForEach(XmindBranchColorMode.allCases) { mode in
                        let selected = activeBranchMode == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                branchColorModeRaw = mode.rawValue
                            }
                        } label: {
                            Text(mode == .rainbow ? "Rainbow" : (mode == .folder ? "Folders" : "Mono"))
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("BRANCH LINE")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                    ForEach(XmindLineStyle.allCases) { line in
                        let selected = activeLineStyle == line
                        Button {
                            lineStyleRaw = line.rawValue
                        } label: {
                            Text(line.displayName)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("TYPOGRAPHY (PRO)")
                HStack(spacing: 5) {
                    ForEach(XmindFontFamily.allCases) { fam in
                        let selected = activeFontFamily == fam
                        Button {
                            fontFamilyRaw = fam.rawValue
                        } label: {
                            Text(fam.displayName)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: fam.swiftUIDesign))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("SMART NUMBERING")
                HStack(spacing: 5) {
                    ForEach(XmindNumberingStyle.allCases) { num in
                        let selected = activeNumberingStyle == num
                        Button {
                            numberingStyleRaw = num.rawValue
                        } label: {
                            Text(num.displayName)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .rounded))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("BRANCH WEIGHT")
                HStack(spacing: 5) {
                    ForEach(XmindBranchWeight.allCases) { w in
                        let selected = activeBranchWeight == w
                        Button {
                            branchWeightRaw = w.rawValue
                        } label: {
                            Text(w.displayName)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle(isOn: $handDrawnStyle) {
                HStack(spacing: 6) {
                    Image(systemName: "pencil.and.scribble")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(handDrawnStyle ? Color.accentColor : palette.secondaryText)
                    Text("Hand-Drawn Style (手绘)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    // MARK: - MAP TAB: 4. Canvas & Filters

    private var canvasFiltersSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("CANVAS & FILTERS")

            HStack(spacing: 5) {
                scopePill("All", active: !isLocalScope) { isLocalScope = false }
                scopePill("1-Hop", active: isLocalScope && localDepth == 1) { isLocalScope = true; localDepth = 1 }
                scopePill("2-Hop", active: isLocalScope && localDepth == 2) { isLocalScope = true; localDepth = 2 }
            }

            if !folders.isEmpty {
                Picker("Folder", selection: $folderFilterId) {
                    Text("All Folders").tag(UUID?.none)
                    ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Text(folder.name).tag(UUID?.some(folder.id))
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            Toggle("Show Dot Grid", isOn: $showDotGrid)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)

            Toggle("Show Mini-Map", isOn: $showMiniMap)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)

            Toggle("Show #Tag Links", isOn: $includeSharedTagEdges)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)

            Toggle("Snap on Drop", isOn: $snapToGrid)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)
        }
    }

    // MARK: - MAP TAB: 4.5. SVIP Map Version Snapshots (Time-Machine)

    private var snapshotsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("VERSION SNAPSHOTS (SVIP)")
            HStack(spacing: 5) {
                TextField("Snapshot name…", text: $snapshotNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit {
                        onSaveSnapshot(snapshotNameDraft)
                        snapshotNameDraft = ""
                    }
                Button {
                    onSaveSnapshot(snapshotNameDraft)
                    snapshotNameDraft = ""
                } label: {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .help("Save Map Snapshot")
            }

            if !styleStore.savedSnapshots.isEmpty {
                VStack(spacing: 5) {
                    ForEach(styleStore.savedSnapshots.prefix(5)) { snap in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(snap.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                Text("\(snap.topicCount) topics · \(snap.annotationCount) annotations")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            Spacer(minLength: 4)
                            Button("Restore") {
                                onRestoreSnapshot(snap)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))

                            Button {
                                styleStore.deleteMapSnapshot(id: snap.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(palette.tertiaryText)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                    }
                }
            }
        }
    }

    // MARK: - MAP TAB: 5. Pro Export & Import Studio (1x/2x/3x PNG, Transparent PNG, PDF, SVG, .xmind, OPML, MD)

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader("EXPORT & INTEROP (PRO)")

            HStack(spacing: 5) {
                Text("PNG Scale")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                ForEach([1.0, 2.0, 3.0], id: \.self) { s in
                    let active = abs(exportScale - s) < 0.05
                    Button {
                        exportScale = s
                    } label: {
                        Text("\(Int(s))x")
                            .font(.system(size: 10.5, weight: active ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(active ? .white : palette.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(active ? Color.accentColor : palette.chipFill))
                    }
                    .buttonStyle(.plain)
                }
            }

            Toggle("Transparent PNG Background", isOn: $exportTransparentPNG)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.primaryText)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(XmindExportFormat.allCases) { fmt in
                    Button {
                        onExport(fmt)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: fmt.systemImage)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(fmt.displayName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.primaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6.5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(palette.hudBorder, lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let onImportWorkbook {
                Button(action: onImportWorkbook) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Import .xmind / .opml…")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(Color.accentColor.opacity(palette.isDark ? 0.18 : 0.10)))
                    .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - TOPIC TAB: Shape, Color, 18 Categorized Markers, Boundary, Summary, Relationship & Order

    @ViewBuilder
    private var topicTabContent: some View {
        if let topic = focusedTopic {
            let sid = styleStore.activeSheetId
            let activeShape = styleStore.shapeByNodeId[topic.id]
            let activeCustomColor = styleStore.customColorByNodeId[topic.id]
            let activeMarker = styleStore.markerByNodeId[topic.id]
            let activeBoundary = styleStore.boundary(for: topic.id, inSheet: sid)
            let activeSummary = styleStore.summary(for: topic.id, inSheet: sid)

            VStack(alignment: .leading, spacing: 15) {
                // Selected Topic Header Badge
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(GraphTheme.swiftUIColor(hex: topic.accentHex))
                        .frame(width: 4, height: 22)
                    Text(topic.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.chipFill))

                // 1. Topic Shape (6 Shapes)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        sectionHeader("SHAPE")
                        Spacer()
                        if activeShape != nil {
                            Button("Auto") { styleStore.setShape(nil, for: topic.id) }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                        ForEach(XmindTopicShape.allCases) { shape in
                            let selected = activeShape == shape
                            Button {
                                styleStore.setShape(selected ? nil : shape, for: topic.id)
                            } label: {
                                VStack(spacing: 3) {
                                    Image(systemName: shape.systemImage)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(shape.displayName)
                                        .font(.system(size: 9.5, weight: selected ? .semibold : .medium))
                                }
                                .foregroundStyle(selected ? Color.accentColor : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                sectionDivider

                // 2. Topic Color Swatches
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        sectionHeader("TOPIC COLOR")
                        Spacer()
                        if activeCustomColor != nil {
                            Button("Theme") { styleStore.setCustomColor(nil, for: topic.id) }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    HStack(spacing: 7) {
                        ForEach(XmindColorTheme.customColorSwatches, id: \.hex) { swatch in
                            let selected = activeCustomColor == swatch.hex
                            Button {
                                styleStore.setCustomColor(selected ? nil : swatch.hex, for: topic.id)
                            } label: {
                                Circle()
                                    .fill(GraphTheme.swiftUIColor(hex: swatch.hex))
                                    .frame(width: 21, height: 21)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.white, lineWidth: selected ? 2.2 : 0)
                                            .padding(1.5)
                                    )
                                    .overlay(
                                        Circle()
                                            .strokeBorder(selected ? Color.accentColor : Color.black.opacity(0.10), lineWidth: selected ? 1.5 : 0.6)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(swatch.name)
                        }
                    }
                }

                sectionDivider

                // 3. Structural Annotations (Boundary, Summary, Relationship, Sibling Order)
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader("XMIND STRUCTURE")

                    // Boundary Toggle + Inline Title
                    Button {
                        styleStore.toggleBoundary(for: topic.id, defaultTitle: topic.title, colorHex: topic.accentHex, sheetId: sid)
                        syncAnnotationDrafts(for: topic.id)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "rectangle.dashed")
                                .font(.system(size: 12, weight: .semibold))
                            Text(activeBoundary == nil ? "Add Boundary (外框)" : "Remove Boundary")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            if activeBoundary != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(activeBoundary != nil ? Color.accentColor.opacity(0.14) : palette.chipFill))
                    }
                    .buttonStyle(.plain)

                    if let b = activeBoundary {
                        TextField("Boundary title…", text: $boundaryTitleDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .onSubmit {
                                styleStore.updateBoundary(id: b.id, title: boundaryTitleDraft)
                            }
                    }

                    // Summary Toggle + Inline Title
                    Button {
                        styleStore.toggleSummary(for: topic.id, defaultTitle: "Summary", colorHex: topic.accentHex, sheetId: sid)
                        syncAnnotationDrafts(for: topic.id)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "curlybraces")
                                .font(.system(size: 12, weight: .semibold))
                            Text(activeSummary == nil ? "Add Summary (概要)" : "Remove Summary")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            if activeSummary != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(activeSummary != nil ? Color.accentColor.opacity(0.14) : palette.chipFill))
                    }
                    .buttonStyle(.plain)

                    if let s = activeSummary {
                        TextField("Summary label…", text: $summaryTitleDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .onSubmit {
                                styleStore.updateSummary(id: s.id, title: summaryTitleDraft)
                            }
                    }

                    // Draw Relationship (自由关联线)
                    Button {
                        onStartRelationship(topic.id)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.triangle.swap")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Draw Relationship (关联线)")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                        }
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(palette.chipFill))
                    }
                    .buttonStyle(.plain)

                    // Sibling Reorder + Collapse
                    HStack(spacing: 6) {
                        Button {
                            onReorderSibling(topic.id, -1)
                        } label: {
                            Label("Earlier", systemImage: "arrow.up")
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(!topic.canMoveEarlier)
                        .opacity(topic.canMoveEarlier ? 1.0 : 0.42)

                        Button {
                            onReorderSibling(topic.id, 1)
                        } label: {
                            Label("Later", systemImage: "arrow.down")
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(!topic.canMoveLater)
                        .opacity(topic.canMoveLater ? 1.0 : 0.42)
                    }
                    .foregroundStyle(palette.primaryText)

                    if topic.hasChildren {
                        Button {
                            onToggleCollapse(topic.id)
                        } label: {
                            Label(topic.isCollapsed ? "Expand Subtree" : "Collapse Subtree", systemImage: topic.isCollapsed ? "plus.circle" : "minus.circle")
                                .font(.system(size: 11.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.primaryText)

                        Button {
                            onDrillDownBranch(topic.id)
                        } label: {
                            Label("Show Branch Only (专注此分支)", systemImage: "scope")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6.5)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)

                        // Per-Branch Mixed Structure Override (Xmind Pro Exclusive!)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Branch Structure Override")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                            let overrideDir = styleStore.branchStructure(for: topic.id)
                            HStack(spacing: 4) {
                                scopePill("Inherit", active: overrideDir == nil) {
                                    styleStore.setBranchStructure(nil, for: topic.id)
                                }
                                scopePill("Org", active: overrideDir == .topToBottom) {
                                    styleStore.setBranchStructure(.topToBottom, for: topic.id)
                                }
                                scopePill("Tree", active: overrideDir == .treeChart) {
                                    styleStore.setBranchStructure(.treeChart, for: topic.id)
                                }
                            }
                        }
                    }

                    // Format Painter: Copy Style / Paste Style / Reset
                    HStack(spacing: 5) {
                        Button {
                            styleStore.copyStyle(from: topic.id)
                        } label: {
                            Label("Copy", systemImage: "paintbrush")
                                .font(.system(size: 10.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                        .help("Copy Topic Style (⌥⌘C)")

                        Button {
                            _ = styleStore.pasteStyle(to: topic.id)
                        } label: {
                            Label("Paste", systemImage: "doc.on.clipboard")
                                .font(.system(size: 10.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(styleStore.styleClipboard == nil)
                        .opacity(styleStore.styleClipboard == nil ? 0.42 : 1.0)
                        .help("Paste Topic Style (⌥⌘V)")

                        Button {
                            styleStore.resetTopicStyle(for: topic.id)
                            syncAnnotationDrafts(for: topic.id)
                        } label: {
                            Text("Reset")
                                .font(.system(size: 10.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(palette.chipFill))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(palette.primaryText)
                }

                sectionDivider

                // 3.5. Xmind Pro Topic Rich Elements: Callout, Labels, LaTeX Equation & Gantt Task
                VStack(alignment: .leading, spacing: 9) {
                    sectionHeader("PRO ELEMENTS")

                    // Callout (标注气泡)
                    let activeCallout = styleStore.callout(for: topic.id, inSheet: sid)
                    Button {
                        styleStore.toggleCallout(for: topic.id, defaultText: "Key note", colorHex: topic.accentHex, sheetId: sid)
                        syncAnnotationDrafts(for: topic.id)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "bubble.left.and.text.bubble.right")
                                .font(.system(size: 12, weight: .semibold))
                            Text(activeCallout == nil ? "Add Callout (标注气泡)" : "Remove Callout")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            if activeCallout != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(activeCallout != nil ? Color.accentColor.opacity(0.14) : palette.chipFill))
                    }
                    .buttonStyle(.plain)

                    if let c = activeCallout {
                        TextField("Callout text…", text: $calloutTextDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                            .onSubmit {
                                styleStore.updateCallout(id: c.id, text: calloutTextDraft)
                            }
                    }

                    // Topic Labels (彩色标签)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Topic Labels (标签)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                        let currentLabels = styleStore.labels(for: topic.id)
                        if !currentLabels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(currentLabels, id: \.self) { lbl in
                                        HStack(spacing: 4) {
                                            Text(lbl)
                                                .font(.system(size: 10.5, weight: .semibold))
                                            Button {
                                                styleStore.removeLabel(lbl, from: topic.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 8, weight: .bold))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .foregroundStyle(GraphTheme.swiftUIColor(hex: topic.accentHex))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(GraphTheme.swiftUIColor(hex: topic.accentHex).opacity(0.14)))
                                    }
                                }
                            }
                        }
                        HStack(spacing: 5) {
                            TextField("Add label (e.g. MVP, Q1)…", text: $newLabelDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))
                                .onSubmit {
                                    styleStore.addLabel(newLabelDraft, to: topic.id)
                                    newLabelDraft = ""
                                }
                            Button {
                                styleStore.addLabel(newLabelDraft, to: topic.id)
                                newLabelDraft = ""
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 22)
                                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.accentColor))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Topic LaTeX Equation (公式)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("LaTeX Equation (公式)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                            Spacer()
                            if styleStore.equation(for: topic.id) != nil {
                                Button("Clear") {
                                    equationDraft = ""
                                    styleStore.setEquation(nil, for: topic.id)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        TextField(#"e.g. E = mc^2 or \sum_{i=1}^n x_i"#, text: $equationDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit {
                                styleStore.setEquation(equationDraft, for: topic.id)
                            }
                        let preview = XmindLaTeXFormatter.prettyMath(equationDraft)
                        if !preview.isEmpty {
                            Text("Preview: \(preview)")
                                .font(.system(size: 12, weight: .medium, design: .serif))
                                .foregroundStyle(GraphTheme.swiftUIColor(hex: topic.accentHex))
                        }
                    }

                    // Web Hyperlink (超链接)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Web Hyperlink (超链接)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                            Spacer()
                            if styleStore.hyperlinkByNodeId[topic.id] != nil {
                                Button("Clear") {
                                    hyperlinkDraft = ""
                                    styleStore.setHyperlink(nil, for: topic.id)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                        TextField("https://example.com", text: $hyperlinkDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                            .onSubmit {
                                styleStore.setHyperlink(hyperlinkDraft, for: topic.id)
                            }
                    }

                    // Topic Cover Image Banner (封面配图 — SVIP)
                    #if canImport(AppKit)
                    let hasImg = styleStore.imagePathByNodeId[topic.id] != nil
                    HStack(spacing: 6) {
                        Button {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = false
                            panel.allowsMultipleSelection = false
                            panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
                            panel.begin { resp in
                                guard resp == .OK, let url = panel.url else { return }
                                Task { @MainActor in
                                    styleStore.setImagePath(url.path, for: topic.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.badge.plus")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(hasImg ? "Change Cover Image" : "Attach Cover Image (配图)")
                                    .font(.system(size: 11, weight: .semibold))
                                Spacer()
                            }
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(hasImg ? Color.accentColor.opacity(0.14) : palette.chipFill))
                        }
                        .buttonStyle(.plain)

                        if hasImg {
                            Button {
                                styleStore.setImagePath(nil, for: topic.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.red)
                                    .frame(width: 28, height: 28)
                                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.chipFill))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    #endif

                    // 24 Illustrated SVIP Stickers Grid (贴纸)
                    VStack(alignment: .leading, spacing: 6) {
                        let activeSticker = styleStore.stickerByNodeId[topic.id]
                        HStack {
                            Text("SVIP Stickers (24 矢量贴纸)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)
                            Spacer()
                            if activeSticker != nil {
                                Button("Clear") { styleStore.setSticker(nil, for: topic.id) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 5) {
                            ForEach(XmindSticker.allCases) { sticker in
                                let selected = activeSticker == sticker
                                Button {
                                    styleStore.setSticker(selected ? nil : sticker, for: topic.id)
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(LinearGradient(colors: [GraphTheme.swiftUIColor(hex: sticker.primaryHex), GraphTheme.swiftUIColor(hex: sticker.secondaryHex)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 24, height: 24)
                                        Image(systemName: sticker.systemImage)
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(selected ? Color.accentColor.opacity(0.22) : palette.chipFill))
                                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.2))
                                }
                                .buttonStyle(.plain)
                                .help(sticker.displayName)
                            }
                        }
                    }

                    // Gantt Task Info (甘特图任务排期)
                    VStack(alignment: .leading, spacing: 6) {
                        let task = styleStore.task(for: topic.id)
                        Button {
                            if task == nil {
                                _ = styleStore.ensureDefaultTask(for: topic.id)
                                syncAnnotationDrafts(for: topic.id)
                            } else {
                                styleStore.setTask(nil, for: topic.id)
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(task == nil ? "Schedule in Gantt (甘特排期)" : "Remove Gantt Task")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Spacer()
                                if task != nil {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(task != nil ? Color.accentColor.opacity(0.14) : palette.chipFill))
                        }
                        .buttonStyle(.plain)

                        if var t = task {
                            VStack(alignment: .leading, spacing: 6) {
                                DatePicker("Start", selection: Binding(
                                    get: { t.startDate },
                                    set: { newDate in
                                        t.startDate = Calendar.current.startOfDay(for: newDate)
                                        if t.endDate < t.startDate { t.endDate = t.startDate }
                                        styleStore.setTask(t, for: topic.id, syncProgressMarker: false)
                                    }
                                ), displayedComponents: .date)
                                .controlSize(.mini)
                                .font(.system(size: 11))

                                DatePicker("Due", selection: Binding(
                                    get: { t.endDate },
                                    set: { newDate in
                                        t.endDate = max(t.startDate, Calendar.current.startOfDay(for: newDate))
                                        styleStore.setTask(t, for: topic.id, syncProgressMarker: false)
                                    }
                                ), displayedComponents: .date)
                                .controlSize(.mini)
                                .font(.system(size: 11))

                                HStack {
                                    Text("Progress \(t.progress)%")
                                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(palette.secondaryText)
                                    Slider(value: Binding(
                                        get: { Double(t.progress) },
                                        set: { v in
                                            t.progress = Int((v / 5.0).rounded() * 5.0)
                                            styleStore.setTask(t, for: topic.id, syncProgressMarker: true)
                                        }
                                    ), in: 0...100)
                                    .controlSize(.mini)
                                }

                                HStack(spacing: 6) {
                                    TextField("Owner…", text: $assigneeDraft)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11))
                                        .onSubmit {
                                            t.assignee = assigneeDraft
                                            styleStore.setTask(t, for: topic.id, syncProgressMarker: false)
                                        }
                                    Toggle("◆", isOn: Binding(
                                        get: { t.isMilestone },
                                        set: { flag in
                                            t.isMilestone = flag
                                            if flag { t.endDate = t.startDate }
                                            styleStore.setTask(t, for: topic.id, syncProgressMarker: false)
                                        }
                                    ))
                                    .toggleStyle(.button)
                                    .controlSize(.mini)
                                    .help("Toggle Milestone Diamond")
                                }
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(palette.chipFill.opacity(0.65)))
                        }
                    }
                }

                sectionDivider

                // 4. Categorized Xmind Pro Markers (18 Markers)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader("MARKERS")
                        Spacer()
                        if activeMarker != nil {
                            Button("Clear") { styleStore.setMarker(nil, for: topic.id) }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    ForEach(XmindMarkerCategory.allCases) { category in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(category.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.secondaryText)

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
                                ForEach(XmindTopicMarker.markers(in: category)) { marker in
                                    let selected = activeMarker == marker
                                    Button {
                                        styleStore.setMarker(selected ? nil : marker, for: topic.id)
                                    } label: {
                                        Image(systemName: marker.systemImage)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 28)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                    .fill(selected ? Color.accentColor.opacity(0.20) : palette.chipFill)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.2)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .help(marker.displayName)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "hand.tap")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(palette.tertiaryText)
                Text("No Topic Selected")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Text("Hold ⌘ and click any topic (or right-click → Spotlight) to customize its Shape, Color, Markers, Boundary, Summary, or Relationship.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .padding(.horizontal, 8)
        }
    }

    private func scopePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(active ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

/// Crisp procedural miniature mind-map thumbnail rendered inside each Color Theme card.
private struct MiniMindMapThemeThumbnail: View {
    let theme: XmindColorTheme

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let bg = GraphTheme.swiftUIColor(hex: theme.canvasBackgroundHex)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bg))

            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let colors = theme.branchPaletteHexes.map { GraphTheme.swiftUIColor(hex: $0) }
            let targets: [(CGPoint, Int)] = [
                (CGPoint(x: size.width * 0.84, y: size.height * 0.28), 0),
                (CGPoint(x: size.width * 0.84, y: size.height * 0.72), 1),
                (CGPoint(x: size.width * 0.16, y: size.height * 0.28), 2),
                (CGPoint(x: size.width * 0.16, y: size.height * 0.72), 3)
            ]

            for (pt, idx) in targets {
                let c = colors[idx % colors.count]
                var curve = Path()
                curve.move(to: CGPoint(x: cx, y: cy))
                let midX = (cx + pt.x) * 0.5
                curve.addCurve(
                    to: pt,
                    control1: CGPoint(x: midX, y: cy),
                    control2: CGPoint(x: midX, y: pt.y)
                )
                context.stroke(curve, with: .color(c), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

                let pillRect = CGRect(x: pt.x - 10, y: pt.y - 3.5, width: 20, height: 7)
                context.fill(Path(roundedRect: pillRect, cornerRadius: 3), with: .color(c))
            }

            let centerRect = CGRect(x: cx - 15, y: cy - 6, width: 30, height: 12)
            context.fill(
                Path(roundedRect: centerRect, cornerRadius: 4.5),
                with: .color(GraphTheme.swiftUIColor(hex: theme.centralTopicHex))
            )
        }
    }
}
