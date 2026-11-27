import SwiftUI
import AppKit
import AexusCore
import AexusGraph

/// Dedicated Left Sidebar Panel for Draw.io Studio:
/// 1. Multi-Diagram Library (create, templates, import `.drawio`, pin, rename, duplicate, color)
/// 2. 1-Click Bi-Directional Compilers (Note Outline -> Diagram, Folder Subgraph -> Diagram, Diagram -> Synthesis Spec Note)
/// 3. Bound Nodes Inspector on Active Diagram (1-click spotlight jump & Split Studio edit)
/// 4. Drag-and-Drop / 1-Click Note & Folder Library to insert existing Notes onto the Draw.io canvas.
public struct DrawioSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var drawioStore: DrawioStudioStore
    @ObservedObject private var canvasController: DrawioCanvasController
    @Environment(\.colorScheme) private var colorScheme

    @State private var filterText: String = ""
    @State private var isDiagramsExpanded: Bool = true
    @State private var isCompilersExpanded: Bool = true
    @State private var isBoundNodesExpanded: Bool = true
    @State private var isNoteLibraryExpanded: Bool = false
    @State private var renamingDiagramId: UUID? = nil
    @State private var renameDraft: String = ""

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._drawioStore = ObservedObject(wrappedValue: appState.drawioStore)
        self._canvasController = ObservedObject(wrappedValue: appState.drawioStore.canvasController)
    }

    private var isDarkAppearance: Bool {
        switch appState.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    private var filteredDiagrams: [DrawioDiagram] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return drawioStore.diagrams }
        return drawioStore.diagrams.filter { $0.title.lowercased().contains(q) }
    }

    private var filteredBindings: [DrawioNodeBinding] {
        let liveBindings = drawioStore.liveActiveDiagramBindings
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return liveBindings }
        return liveBindings.filter { binding in
            if binding.cellLabel.lowercased().contains(q) || binding.pageName.lowercased().contains(q) {
                return true
            }
            if let note = drawioStore.activeNote(for: binding.noteId) {
                let unlocked = !note.isLocked || appState.isNoteUnlocked(note.id)
                return note.title.lowercased().contains(q) || (unlocked && note.snippet.lowercased().contains(q))
            }
            return false
        }
    }

    public var body: some View {
        let z = sidebarStore.uiZoomScale

        VStack(spacing: 0) {
            panelHeader(z: z)
            HairlineDivider(axis: .horizontal)

            searchFilterBar(z: z)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 14 * min(1.25, z)) {
                    diagramsSection(z: z)

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    quickCompilersSection(z: z)

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    boundNodesSection(z: z)

                    HairlineDivider(axis: .horizontal)
                        .padding(.horizontal, 4)

                    dragInsertNotesSection(z: z)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .onAppear {
            drawioStore.bootstrapIfNeeded()
        }
    }

    // MARK: - Header & Filter

    private func panelHeader(z: CGFloat) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "flowchart.fill")
                    .font(.system(size: 14 * min(1.2, z), weight: .semibold))
                    .foregroundStyle(Color(hex: "#F08705"))
                Text("DRAW.IO")
                    .font(AppleNotesTheme.panelHeaderFont(scale: z))
                    .tracking(0.6)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }

            Spacer(minLength: 4)

            Button {
                drawioStore.importDrawioFilesFromDisk(isDark: isDarkAppearance)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14.5 * min(1.2, z), weight: .medium))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("导入本地 .drawio / .xml 文件")

            Button {
                ensureDrawioCenterActive()
                drawioStore.isTemplateGalleryPresented = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 14.5 * min(1.2, z), weight: .medium))
                    .foregroundStyle(Color(hex: "#F08705"))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("从科研/架构模板新建 Draw.io 画布")

            Button {
                ensureDrawioCenterActive()
                _ = drawioStore.createBlankDiagram(title: "Untitled Diagram", isDark: isDarkAppearance)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16 * min(1.2, z), weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("新建空白 Draw.io 画布")
        }
        .padding(.horizontal, 14)
        .frame(height: round(54 * min(1.25, z)))
    }

    private func searchFilterBar(z: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12 * min(1.15, z)))
                .foregroundStyle(AppleNotesTheme.secondaryText)
            TextField("筛选画布或关联节点…", text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * min(1.15, z)))
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    // MARK: - Section 1: Diagrams List

    private func diagramsSection(z: CGFloat) -> some View {
        let items = filteredDiagrams
        let activeId = drawioStore.activeDiagram?.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                sectionHeaderButton(title: "DIAGRAMS", isExpanded: $isDiagramsExpanded, z: z)
                Text("\(items.count)")
                    .font(.system(size: 12 * z, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .monospacedDigit()
                Spacer()
                Button {
                    ensureDrawioCenterActive()
                    drawioStore.isTemplateGalleryPresented = true
                } label: {
                    Text("+ 模板库")
                        .font(.system(size: 11.5 * min(1.15, z), weight: .semibold))
                        .foregroundStyle(sidebarStore.accessibleAccentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if isDiagramsExpanded {
                LazyVStack(spacing: 4) {
                    ForEach(items) { diagram in
                        let isSelected = (diagram.id == activeId) && (sidebarStore.centerMode == .drawioStudio)
                        diagramRow(diagram: diagram, isSelected: isSelected, z: z)
                    }
                }
            }
        }
    }

    private func diagramRow(diagram: DrawioDiagram, isSelected: Bool, z: CGFloat) -> some View {
        let diagAccent = Color(hex: diagram.accentHex)

        return HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(diagAccent.opacity(0.15))
                    .frame(width: round(26 * min(1.15, z)), height: round(26 * min(1.15, z)))
                Image(systemName: diagram.icon)
                    .font(.system(size: 12.5 * min(1.15, z), weight: .semibold))
                    .foregroundStyle(diagAccent)
            }

            if renamingDiagramId == diagram.id {
                TextField("Diagram Title", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13 * min(1.15, z), weight: .medium))
                    .onSubmit {
                        drawioStore.renameDiagram(id: diagram.id, newTitle: renameDraft)
                        renamingDiagramId = nil
                    }
            } else {
                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 4) {
                        Text(diagram.title)
                            .font(.system(size: 13.5 * min(1.15, z), weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(AppleNotesTheme.primaryText)
                            .lineLimit(1)
                        if diagram.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color(hex: "#F08705"))
                        }
                    }
                    Text("\(diagram.nodeCount) 节点 · \(diagram.pageCount) 页")
                        .font(.system(size: 11 * min(1.1, z)))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: diagAccent) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: diagAccent) : Color.clear, lineWidth: 0.85)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            ensureDrawioCenterActive()
            drawioStore.selectDiagram(id: diagram.id, isDark: isDarkAppearance)
        }
        .contextMenu {
            Button {
                renameDraft = diagram.title
                renamingDiagramId = diagram.id
            } label: {
                Label("重命名画布", systemImage: "pencil")
            }

            Button {
                drawioStore.togglePinDiagram(id: diagram.id)
            } label: {
                Label(diagram.isPinned ? "取消置顶" : "置顶画布", systemImage: diagram.isPinned ? "pin.slash" : "pin")
            }

            Button {
                ensureDrawioCenterActive()
                drawioStore.duplicateDiagram(id: diagram.id, isDark: isDarkAppearance)
            } label: {
                Label("复制画布副本", systemImage: "doc.on.doc")
            }

            Divider()

            Button {
                drawioStore.toggleAutoBindNewNodes(id: diagram.id)
            } label: {
                Label(
                    diagram.autoBindNewNodes ? "✓ 新节点自动创建关联笔记" : "开启新节点自动创建关联笔记",
                    systemImage: "link.badge.plus"
                )
            }

            Button {
                drawioStore.toggleSyncEdgesToNoteLinks(id: diagram.id)
            } label: {
                Label(
                    diagram.syncEdgesToNoteLinks ? "✓ 连线自动同步双链 WikiLink" : "开启连线自动同步双链 WikiLink",
                    systemImage: "arrow.triangle.branch"
                )
            }

            Button {
                ensureDrawioCenterActive()
                if drawioStore.activeDiagram?.id != diagram.id {
                    drawioStore.selectDiagram(id: diagram.id, isDark: isDarkAppearance)
                }
                drawioStore.requestSynthesizeDiagramToNote(id: diagram.id)
            } label: {
                Label("按拓扑顺序汇编为综述笔记", systemImage: "doc.richtext")
            }

            Menu("主题色") {
                ForEach(AppleNotesTheme.folderColorSwatches, id: \.hex) { swatch in
                    Button(swatch.name) {
                        drawioStore.updateDiagramAppearance(id: diagram.id, accentHex: swatch.hex)
                    }
                }
            }

            Divider()

            Button(role: .destructive) {
                drawioStore.deleteDiagram(id: diagram.id, isDark: isDarkAppearance)
            } label: {
                Label("删除画布 (保留关联笔记)", systemImage: "trash")
            }
        }
    }

    // MARK: - Section 2: 1-Click Bi-Directional Compilers

    private func quickCompilersSection(z: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeaderButton(title: "ORGANIC FUSION", isExpanded: $isCompilersExpanded, z: z)
                .padding(.horizontal, 4)

            if isCompilersExpanded {
                VStack(spacing: 5) {
                    // 1. Folder Subgraph -> Draw.io
                    Menu {
                        Button("全部解锁笔记知识网络 → Draw.io") {
                            _ = drawioStore.compileFolderSubgraphToDiagram(folderId: nil, direction: .leftToRight, isDark: isDarkAppearance)
                        }
                        Divider()
                        ForEach(sidebarStore.snapshot.folders) { folder in
                            Button("文件夹「\(folder.name)」→ Draw.io") {
                                _ = drawioStore.compileFolderSubgraphToDiagram(folderId: folder.id, direction: .leftToRight, isDark: isDarkAppearance)
                            }
                        }
                    } label: {
                        fusionActionCardLabel(
                            icon: "point.3.connected.trianglepath.dotted",
                            tint: Color(hex: "#7C3AED"),
                            title: "文件夹双链网络 → 架构图",
                            subtitle: "将笔记与双链自动排版为可编辑 Draw.io",
                            z: z
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .buttonStyle(.plain)

                    // 2. Active Note Outline -> Draw.io
                    Button {
                        let splitCandidate = drawioStore.resolvedEffectiveSplitNoteId
                            .flatMap { drawioStore.activeNote(for: $0) }
                            .flatMap { !appState.isNoteRedactedLocked($0) ? $0 : nil }
                        let activeCandidate = appState.activeNote
                            .flatMap { !$0.isDeleted && !appState.isNoteRedactedLocked($0) ? $0 : nil }
                        let sourceNote = splitCandidate ?? activeCandidate ?? appState.readableActiveNotes.first
                        if let sourceNote {
                            _ = drawioStore.compileNoteToDiagram(
                                note: sourceNote,
                                direction: .leftToRight,
                                splitHeadingsIntoSubNotes: true,
                                isDark: isDarkAppearance
                            )
                        } else {
                            appState.showToast("请先创建或选择一篇笔记", icon: "doc.text", isError: true)
                        }
                    } label: {
                        fusionActionCardLabel(
                            icon: "wand.and.stars",
                            tint: Color(hex: "#2563EB"),
                            title: "当前笔记大纲/公式 → 架构图",
                            subtitle: "自动提取各级标题、Checklist 与 LaTeX",
                            z: z
                        )
                    }
                    .buttonStyle(.plain)

                    // 3. Diagram -> Topological Synthesis Note
                    Button {
                        ensureDrawioCenterActive()
                        drawioStore.requestSynthesizeDiagramToNote()
                    } label: {
                        fusionActionCardLabel(
                            icon: "doc.richtext",
                            tint: Color(hex: "#059669"),
                            title: "当前架构图 → 拓扑综述长文",
                            subtitle: "按上下游连线顺序一键汇编模块说明书",
                            z: z
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func fusionActionCardLabel(icon: String, tint: Color, title: String, subtitle: String, z: CGFloat) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5 * min(1.12, z), weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10.5 * min(1.1, z)))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppleNotesTheme.secondarySurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Section 3: Bound Nodes on Active Diagram

    private func boundNodesSection(z: CGFloat) -> some View {
        let bindings = filteredBindings
        let activeCellId = canvasController.selectedCellId

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                sectionHeaderButton(title: "NODES ON CANVAS", isExpanded: $isBoundNodesExpanded, z: z)
                Text("\(bindings.count)")
                    .font(.system(size: 12 * z, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                    .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 4)

            if isBoundNodesExpanded {
                if bindings.isEmpty {
                    Text("在画布拖入任意图形，即可自动生成并绑定一篇专属笔记。")
                        .font(.system(size: 11.5 * min(1.1, z)))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                } else {
                    LazyVStack(spacing: 3.5) {
                        ForEach(bindings) { binding in
                            let note = drawioStore.activeNote(for: binding.noteId)
                            let isNoteReadable = note.map { !$0.isLocked || appState.isNoteUnlocked($0.id) } ?? true
                            let isSelected = (binding.cellId == activeCellId)
                            let displayTitle = note?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                                ? note!.title
                                : (binding.cellLabel.isEmpty ? "Untitled Node" : binding.cellLabel)
                            let checklist = (isNoteReadable ? note.map { DrawioCompilerEngine.countChecklist(in: $0.document) } : nil) ?? (0, 0)

                            Button {
                                ensureDrawioCenterActive()
                                drawioStore.splitStudioNoteId = binding.noteId
                                drawioStore.isSplitStudioVisible = true
                                canvasController.spotlight(
                                    pageId: binding.pageId,
                                    cellId: binding.cellId,
                                    noteId: binding.noteId
                                )
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(isSelected ? Color(hex: "#F08705") : AppleNotesTheme.tertiaryText.opacity(0.6))
                                        .frame(width: 6.5, height: 6.5)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(displayTitle)
                                            .font(.system(size: 12.5 * min(1.12, z), weight: isSelected ? .semibold : .regular))
                                            .foregroundStyle(AppleNotesTheme.primaryText)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(binding.pageName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                                            if !isNoteReadable {
                                                Image(systemName: "lock.fill")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                                            } else if checklist.1 > 0 {
                                                Text("✓ \(checklist.0)/\(checklist.1)")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(checklist.0 == checklist.1 ? Color.green : Color.orange)
                                            } else if let wc = note?.wordCount, wc > 0 {
                                                Text("\(wc)w")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                                            }
                                        }
                                    }
                                    Spacer(minLength: 2)
                                    Image(systemName: "scope")
                                        .font(.system(size: 11))
                                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? Color(hex: "#F08705").opacity(0.14) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Section 4: Drag or 1-Click Insert Existing Notes / Folders onto Canvas

    private func dragInsertNotesSection(z: CGFloat) -> some View {
        let unlockedNotes = appState.readableActiveNotes.filter { note in
            let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return note.title.lowercased().contains(q) || note.snippet.lowercased().contains(q)
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                sectionHeaderButton(title: "INSERT / DRAG NOTES", isExpanded: $isNoteLibraryExpanded, z: z)
                Spacer()
                Text("拖拽入图")
                    .font(.system(size: 10.5 * min(1.1, z), weight: .medium))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
            }
            .padding(.horizontal, 4)

            if isNoteLibraryExpanded {
                LazyVStack(spacing: 3.5) {
                    ForEach(sidebarStore.snapshot.folders) { folder in
                        HStack(spacing: 7) {
                            Image(systemName: folder.icon)
                                .font(.system(size: 12))
                                .foregroundStyle(Color(hex: folder.colorHex ?? "#F08705"))
                            Text(folder.name)
                                .font(.system(size: 12.5 * min(1.1, z), weight: .medium))
                                .foregroundStyle(AppleNotesTheme.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                ensureDrawioCenterActive()
                                drawioStore.insertFolderSubgraphOntoActiveCanvas(folderId: folder.id)
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color(hex: "#F08705"))
                            }
                            .buttonStyle(.plain)
                            .help("将此文件夹下全部笔记与双链插入当前画布")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(AppleNotesTheme.secondarySurface.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onDrag {
                            NSItemProvider(object: "aexus-folder:\(folder.id.uuidString)" as NSString)
                        }
                    }

                    ForEach(unlockedNotes.prefix(40)) { note in
                        let title = note.title.isEmpty ? "Untitled Note" : note.title
                        HStack(spacing: 7) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 11.5))
                                .foregroundStyle(AppleNotesTheme.secondaryText)
                            Text(title)
                                .font(.system(size: 12 * min(1.1, z)))
                                .foregroundStyle(AppleNotesTheme.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Button {
                                ensureDrawioCenterActive()
                                drawioStore.insertNoteOntoActiveCanvas(noteId: note.id)
                            } label: {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(sidebarStore.accessibleAccentColor)
                            }
                            .buttonStyle(.plain)
                            .help("将此笔记作为绑定节点插入当前画布")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4.5)
                        .contentShape(Rectangle())
                        .onDrag {
                            NSItemProvider(object: "aexus-note:\(note.id.uuidString)" as NSString)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func sectionHeaderButton(title: String, isExpanded: Binding<Bool>, z: CGFloat) -> some View {
        Button {
            isExpanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5 * z, weight: .bold))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                Text(title)
                    .font(AppleNotesTheme.sidebarSectionFont(scale: z))
                    .tracking(0.6)
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ensureDrawioCenterActive() {
        if appState.isFocusMode {
            appState.isFocusMode = false
        }
        if sidebarStore.centerMode != .drawioStudio {
            sidebarStore.centerMode = .drawioStudio
        }
    }
}
