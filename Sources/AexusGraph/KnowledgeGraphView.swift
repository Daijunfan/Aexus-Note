import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Graph Simulation Controller

/// Drives graph construction, deterministic layout execution, and adaptive 60fps convergence on the main actor.
@MainActor
final class KnowledgeGraphController: ObservableObject {
    @Published var graph: KnowledgeGraph = KnowledgeGraph()
    @Published var viewport: GraphViewportTransform = GraphViewportTransform()
    @Published var isSimulating: Bool = false
    @Published var hoveredNodeId: UUID?
    @Published var draggingNodeId: UUID?
    @Published var activeVisualizationMode: GraphVisualizationMode = .forceGraph
    @Published var mindmapParentByNodeId: [UUID: UUID] = [:]

    private var forceLayout: ForceDirectedGraphLayout
    private var radialLayout: RadialLocalGraphLayout
    private var mindmapLayout: MindmapPreviewLayout
    private var simulationTask: Task<Void, Never>?
    private var currentCanvasSize: CGSize = CGSize(width: 800, height: 600)
    private var lastCenterNoteId: UUID?
    private var isMiniMode: Bool = false
    private var hasDoneInitialFit: Bool = false

    init(isMiniMode: Bool = false) {
        self.isMiniMode = isMiniMode
        self.forceLayout = ForceDirectedGraphLayout(
            bounds: isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 800, height: 600),
            configuration: isMiniMode ? .mini : ForceLayoutConfiguration()
        )
        self.radialLayout = RadialLocalGraphLayout(
            bounds: isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 800, height: 600)
        )
        self.mindmapLayout = MindmapPreviewLayout(
            bounds: isMiniMode ? CGSize(width: 260, height: 180) : CGSize(width: 800, height: 600)
        )
    }

    deinit {
        simulationTask?.cancel()
    }

    func stopSimulation() {
        simulationTask?.cancel()
        simulationTask = nil
        isSimulating = false
    }

    func updateCanvasSize(_ newSize: CGSize) {
        guard newSize.width > 40, newSize.height > 40 else { return }
        let deltaW = abs(newSize.width - currentCanvasSize.width)
        let deltaH = abs(newSize.height - currentCanvasSize.height)
        guard deltaW > 4 || deltaH > 4 else { return }
        currentCanvasSize = newSize
        forceLayout.bounds = newSize
        radialLayout.bounds = newSize
        mindmapLayout.bounds = newSize
        if !graph.isEmpty && (isMiniMode || !hasDoneInitialFit) {
            fitToViewport(padding: isMiniMode ? 24 : 52)
            hasDoneInitialFit = true
        }
    }

    /// Rebuilds the graph with current filters and smoothly prepares/converges layout.
    func rebuild(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isLocalScope: Bool,
        localDepth: Int,
        includeSharedTagEdges: Bool,
        folderFilterId: UUID?,
        searchQuery: String,
        visualizationMode: GraphVisualizationMode,
        preservePositions: Bool = true,
        fitCamera: Bool = true
    ) {
        let previousPositions: [UUID: CGPoint] = preservePositions
            ? Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.position) })
            : [:]

        activeVisualizationMode = visualizationMode
        lastCenterNoteId = selectedNoteId

        let fullGraph = KnowledgeGraph.build(
            notes: notes,
            folders: folders,
            links: links,
            includeSharedTagEdges: includeSharedTagEdges,
            includeDeletedNotes: false,
            folderFilterId: isMiniMode ? nil : folderFilterId,
            searchQuery: isMiniMode ? "" : searchQuery
        )

        var workingGraph: KnowledgeGraph
        if isMiniMode {
            if let centerId = selectedNoteId, fullGraph.node(for: centerId) != nil {
                var extracted = fullGraph.extractLocalSubgraph(centerNoteId: centerId, depth: 1)
                // In mini mode, if the note has 0 explicit links, softly check shared-tag peers so the preview stays informative.
                if extracted.nodes.count <= 1 && !includeSharedTagEdges {
                    let tagEnriched = KnowledgeGraph.build(
                        notes: notes,
                        folders: folders,
                        links: links,
                        includeSharedTagEdges: true,
                        includeDeletedNotes: false
                    )
                    let tagLocal = tagEnriched.extractLocalSubgraph(centerNoteId: centerId, depth: 1)
                    if tagLocal.nodes.count > 1 {
                        extracted = tagLocal
                    }
                }
                workingGraph = extracted
            } else {
                // Never dump the whole vault into the compact mini preview when selectedNoteId is absent.
                workingGraph = KnowledgeGraph()
            }
        } else if isLocalScope {
            if let centerId = selectedNoteId, fullGraph.node(for: centerId) != nil {
                workingGraph = fullGraph.extractLocalSubgraph(centerNoteId: centerId, depth: localDepth)
            } else if let fallbackHub = fullGraph.nodes.max(by: { $0.degree < $1.degree }) {
                workingGraph = fullGraph.extractLocalSubgraph(centerNoteId: fallbackHub.id, depth: localDepth)
            } else {
                workingGraph = KnowledgeGraph()
            }
        } else {
            workingGraph = fullGraph
        }

        // Carry over prior positions for smoothly animating incremental updates.
        if preservePositions && !previousPositions.isEmpty {
            for idx in workingGraph.nodes.indices {
                if let prev = previousPositions[workingGraph.nodes[idx].id] {
                    workingGraph.nodes[idx].position = prev
                }
            }
        }

        let effectiveSize = currentCanvasSize
        switch visualizationMode {
        case .forceGraph:
            mindmapParentByNodeId = [:]
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: preservePositions && !previousPositions.isEmpty
            )
            // Synchronously pre-step so the graph opens cleanly laid out on frame 1.
            let preSteps = preservePositions && !previousPositions.isEmpty ? 12 : (isMiniMode ? 55 : 65)
            _ = forceLayout.step(graph: &workingGraph, iterations: preSteps)

        case .radialLocal:
            mindmapParentByNodeId = [:]
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: true
            )
            radialLayout.prepare(graph: &workingGraph, centerNoteId: selectedNoteId, in: effectiveSize)
            _ = radialLayout.step(graph: &workingGraph, iterations: preservePositions ? 3 : 22)

        case .mindmapReady:
            forceLayout.prepare(
                graph: &workingGraph,
                centerNoteId: selectedNoteId,
                in: effectiveSize,
                preserveExistingPositions: true
            )
            mindmapLayout.prepare(graph: &workingGraph, centerNoteId: selectedNoteId, in: effectiveSize)
            mindmapParentByNodeId = mindmapLayout.parentByNodeId
            _ = mindmapLayout.step(graph: &workingGraph, iterations: preservePositions ? 3 : 24)
        }

        graph = workingGraph
        if let hovered = hoveredNodeId, graph.node(for: hovered) == nil {
            hoveredNodeId = nil
        }
        if fitCamera || isMiniMode || !hasDoneInitialFit {
            fitToViewport(padding: isMiniMode ? 24 : 56)
            if !workingGraph.isEmpty {
                hasDoneInitialFit = true
            }
        }
        startAnimationLoop()
    }

    func resetAndReheat(centerNoteId: UUID?) {
        guard !graph.isEmpty else { return }
        for i in graph.nodes.indices {
            graph.nodes[i].isFixed = false
            graph.nodes[i].position = .zero
            graph.nodes[i].velocity = .zero
        }
        switch activeVisualizationMode {
        case .forceGraph:
            forceLayout.prepare(
                graph: &graph,
                centerNoteId: centerNoteId ?? lastCenterNoteId,
                in: currentCanvasSize,
                preserveExistingPositions: false
            )
            _ = forceLayout.step(graph: &graph, iterations: 28)
            forceLayout.reheat(alpha: 0.95)
        case .radialLocal:
            radialLayout.prepare(graph: &graph, centerNoteId: centerNoteId ?? lastCenterNoteId, in: currentCanvasSize)
            radialLayout.reheat(alpha: 0.95)
            _ = radialLayout.step(graph: &graph, iterations: 4)
        case .mindmapReady:
            mindmapLayout.prepare(graph: &graph, centerNoteId: centerNoteId ?? lastCenterNoteId, in: currentCanvasSize)
            mindmapParentByNodeId = mindmapLayout.parentByNodeId
            mindmapLayout.reheat(alpha: 0.95)
            _ = mindmapLayout.step(graph: &graph, iterations: 4)
        }
        fitToViewport(padding: isMiniMode ? 24 : 56)
        startAnimationLoop()
    }

    func fitToViewport(padding: CGFloat = 52) {
        viewport = GraphViewportTransform.fit(nodes: graph.nodes, in: currentCanvasSize, padding: padding)
    }

    func centerCamera(on nodeId: UUID) {
        guard let node = graph.node(for: nodeId) else { return }
        let viewCenterX = currentCanvasSize.width * 0.5
        let viewCenterY = currentCanvasSize.height * 0.5
        let targetZoom = max(viewport.zoomScale, isMiniMode ? 1.0 : 1.15)
        viewport.zoomScale = GraphViewportTransform.clampedZoom(targetZoom)
        viewport.panOffset = CGSize(
            width: (viewCenterX - node.position.x) * viewport.zoomScale,
            height: (viewCenterY - node.position.y) * viewport.zoomScale
        )
    }

    func beginDraggingNode(_ nodeId: UUID) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        draggingNodeId = nodeId
        graph.nodes[idx].isFixed = true
        graph.nodes[idx].velocity = .zero
        if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.45)
            startAnimationLoop()
        }
    }

    func updateDraggingNode(_ nodeId: UUID, toScreenPoint screenPoint: CGPoint) {
        guard let idx = graph.indexOfNode(nodeId) else { return }
        let worldPoint = viewport.screenToWorld(screenPoint, viewportSize: currentCanvasSize)
        if worldPoint.x.isFinite && worldPoint.y.isFinite {
            graph.nodes[idx].position = worldPoint
            graph.nodes[idx].velocity = .zero
        }
        if activeVisualizationMode == .forceGraph && !isSimulating {
            forceLayout.reheat(alpha: 0.35)
            startAnimationLoop()
        }
    }

    func endDraggingNode(_ nodeId: UUID, keepPinned: Bool = false) {
        if let idx = graph.indexOfNode(nodeId) {
            graph.nodes[idx].isFixed = keepPinned
        }
        draggingNodeId = nil
        if activeVisualizationMode == .forceGraph {
            forceLayout.reheat(alpha: 0.30)
            startAnimationLoop()
        }
    }

    func startAnimationLoop() {
        simulationTask?.cancel()
        guard !graph.isEmpty else {
            isSimulating = false
            return
        }
        isSimulating = true

        simulationTask = Task { [weak self] in
            var frames = 0
            let maxFrames = 320
            while !Task.isCancelled && frames < maxFrames {
                guard let self else { return }
                let energy = self.stepSingleFrame()
                frames += 1

                let settled: Bool
                switch self.activeVisualizationMode {
                case .forceGraph:
                    settled = self.forceLayout.isSettled(energy: energy) && self.draggingNodeId == nil
                case .radialLocal:
                    settled = self.radialLayout.isSettled(energy: energy)
                case .mindmapReady:
                    settled = self.mindmapLayout.isSettled(energy: energy)
                }

                if settled {
                    break
                }

                do {
                    try await Task.sleep(nanoseconds: 16_666_667) // ~60 FPS
                } catch {
                    break
                }
            }
            if let self, !Task.isCancelled {
                self.isSimulating = false
            }
        }
    }

    private func stepSingleFrame() -> Double {
        var nextGraph = graph
        let energy: Double
        switch activeVisualizationMode {
        case .forceGraph:
            energy = forceLayout.step(graph: &nextGraph, iterations: 1)
        case .radialLocal:
            energy = radialLayout.step(graph: &nextGraph, iterations: 1)
        case .mindmapReady:
            energy = mindmapLayout.step(graph: &nextGraph, iterations: 1)
        }
        graph = nextGraph
        return energy
    }
}

// MARK: - KnowledgeGraphView

/// Interactive high-FPS SwiftUI Canvas knowledge graph supporting Force Graph, Radial Focus, and Phase 2 Mindmap Preview.
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let onSelectNote: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var controller: KnowledgeGraphController

    // Full-mode toolbar state
    @State private var isLocalScope: Bool = false
    @State private var localDepth: Int = 1
    @State private var includeSharedTagEdges: Bool = false
    @State private var folderFilterId: UUID? = nil
    @State private var searchQuery: String = ""
    @State private var visualizationMode: GraphVisualizationMode = .forceGraph

    // Gesture scratch state
    @State private var canvasSize: CGSize = CGSize(width: 800, height: 600)
    @State private var panStartOffset: CGSize?
    @State private var magnificationStartZoom: CGFloat?
    @State private var isHoveringMiniCanvas: Bool = false

    public init(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isMiniMode: Bool = false,
        onSelectNote: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.onSelectNote = onSelectNote
        _controller = StateObject(wrappedValue: KnowledgeGraphController(isMiniMode: isMiniMode))
    }

    private var dataSignature: Int {
        var hasher = Hasher()
        hasher.combine(notes.count)
        for note in notes {
            hasher.combine(note.id)
            hasher.combine(note.title)
            hasher.combine(note.folderId)
            hasher.combine(note.isDeleted)
            hasher.combine(note.isLocked)
            hasher.combine(note.isPinned)
            hasher.combine(note.tags)
        }
        hasher.combine(links.count)
        for link in links {
            hasher.combine(link.sourceNoteId)
            hasher.combine(link.targetNoteId)
            hasher.combine(link.targetTitle)
        }
        hasher.combine(folders.count)
        for folder in folders {
            hasher.combine(folder.id)
            hasher.combine(folder.colorHex)
            hasher.combine(folder.name)
        }
        return hasher.finalize()
    }

    private var scopeAndFilterSignature: Int {
        var hasher = Hasher()
        hasher.combine(isLocalScope)
        hasher.combine(localDepth)
        hasher.combine(includeSharedTagEdges)
        hasher.combine(folderFilterId)
        hasher.combine(searchQuery)
        hasher.combine(visualizationMode)
        return hasher.finalize()
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !isMiniMode {
                fullModeToolbar
                Divider()
            }

            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    canvasBackground

                    if controller.graph.isEmpty {
                        emptyGraphOverlay
                    } else {
                        interactiveCanvas(size: size)
                    }

                    if !isMiniMode {
                        fullModeHUD(size: size)
                    } else {
                        miniModeHUD
                    }
                }
                .clipped()
                .onAppear {
                    canvasSize = size
                    controller.updateCanvasSize(size)
                    triggerRebuild(preservePositions: false, fitCamera: true)
                }
                .onChange(of: size) { _, newSize in
                    canvasSize = newSize
                    controller.updateCanvasSize(newSize)
                }
                .onChange(of: dataSignature) { _, _ in
                    triggerRebuild(preservePositions: true, fitCamera: isMiniMode)
                }
                .onChange(of: scopeAndFilterSignature) { _, _ in
                    triggerRebuild(preservePositions: true, fitCamera: true)
                }
                .onChange(of: selectedNoteId) { _, _ in
                    // Preserve the user's pan/zoom camera in Global Force mode; only re-layout when selection drives the view structure.
                    if isMiniMode || isLocalScope || visualizationMode != .forceGraph {
                        triggerRebuild(preservePositions: true, fitCamera: true)
                    }
                }
                .onDisappear {
                    controller.stopSimulation()
                }
                .background {
                    if !isMiniMode {
                        GraphScrollWheelMonitor { deltaY, localPoint in
                            guard !controller.graph.isEmpty else { return }
                            let factor: CGFloat = deltaY > 0 ? 1.09 : 0.92
                            controller.viewport.zoom(by: factor, around: localPoint, viewportSize: size)
                        }
                    }
                }
            }
        }
        .background(isMiniMode ? Color.clear : surfaceBackgroundColor)
    }

    // MARK: - Full Mode Toolbar

    private var fullModeToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // Scope Toggle: Global vs Local
                Picker("Scope", selection: $isLocalScope) {
                    Text("Global").tag(false)
                    Text("Local").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 132)
                .help("Switch between all notes and the local neighborhood of the selected note")

                // Local Hop Depth Picker
                if isLocalScope {
                    Picker("Depth", selection: $localDepth) {
                        Text("1-Hop").tag(1)
                        Text("2-Hop").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 112)
                    .help("Neighborhood hop distance around the focused note")
                }

                Divider()
                    .frame(height: 18)

                // Visualization Mode (Force / Radial / Phase 2 Mindmap)
                HStack(spacing: 4) {
                    ForEach(GraphVisualizationMode.allCases) { mode in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                visualizationMode = mode
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode.systemImage)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(mode.displayName)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(visualizationMode == mode ? GraphTheme.accentYellow.opacity(0.22) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        visualizationMode == mode ? GraphTheme.accentYellow.opacity(0.85) : Color.primary.opacity(0.10),
                                        lineWidth: 1
                                    )
                            )
                            .foregroundStyle(visualizationMode == mode ? GraphTheme.accentYellow : .primary)
                        }
                        .buttonStyle(.plain)
                        .help(mode == .mindmapReady ? "Phase 2 Obsidian-style Mindmap layout preview" : mode.displayName)
                    }
                }

                Divider()
                    .frame(height: 18)

                // Shared Tag Edges Toggle
                Button {
                    includeSharedTagEdges.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "number")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Tag Edges")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(includeSharedTagEdges ? GraphTheme.accentYellow.opacity(0.20) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                includeSharedTagEdges ? GraphTheme.accentYellow.opacity(0.8) : Color.primary.opacity(0.10),
                                lineWidth: 1
                            )
                    )
                    .foregroundStyle(includeSharedTagEdges ? GraphTheme.accentYellow : .secondary)
                }
                .buttonStyle(.plain)
                .help("Show dashed edges between notes that share #tags")

                // Folder Filter Menu
                Menu {
                    Button {
                        folderFilterId = nil
                    } label: {
                        HStack {
                            Text("All Folders")
                            if folderFilterId == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }

                    Divider()

                    ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Button {
                            folderFilterId = folder.id
                        } label: {
                            HStack {
                                Image(systemName: folder.icon)
                                Text(folder.name)
                                if folderFilterId == folder.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let activeFolder = folders.first(where: { $0.id == folderFilterId }) {
                            Circle()
                                .fill(GraphTheme.swiftUIColor(hex: GraphTheme.resolvedFolderColorHex(folderId: activeFolder.id, explicitHex: activeFolder.colorHex)))
                                .frame(width: 7, height: 7)
                            Text(activeFolder.name)
                                .lineLimit(1)
                        } else {
                            Image(systemName: "folder")
                                .font(.system(size: 11))
                            Text("All Folders")
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(folderFilterId != nil ? GraphTheme.accentYellow.opacity(0.16) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // Search Filter Input
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Filter nodes…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .frame(width: 126)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            searchQuery.isEmpty ? Color.primary.opacity(0.10) : GraphTheme.accentYellow.opacity(0.75),
                            lineWidth: 1
                        )
                )

                // Reset / Re-heat Layout
                Button {
                    controller.resetAndReheat(centerNoteId: selectedNoteId)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Re-heat")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Reset camera and re-heat physics simulation")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(toolbarBackgroundColor)
    }

    // MARK: - Interactive Canvas

    private func interactiveCanvas(size: CGSize) -> some View {
        let graph = controller.graph
        let viewport = controller.viewport
        let hoveredId = controller.hoveredNodeId
        let draggingId = controller.draggingNodeId
        let activeFocusId = draggingId ?? hoveredId
        let focusNeighbors: Set<UUID> = activeFocusId.map { graph.neighbors(of: $0).union([$0]) } ?? []
        let activeMode = controller.activeVisualizationMode
        let mindmapParents = controller.mindmapParentByNodeId
        let isDark = colorScheme == .dark

        return Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: false) { context, canvasRectSize in
            // 1. Subtle dot-grid background in full mode
            if !isMiniMode {
                drawBackgroundDotGrid(
                    in: &context,
                    size: canvasRectSize,
                    viewport: viewport,
                    isDark: isDark
                )
            }

            // 2. Subtle concentric guide rings in Radial mode
            if activeMode == .radialLocal && !isMiniMode {
                drawRadialGuides(
                    in: &context,
                    size: canvasRectSize,
                    viewport: viewport,
                    isDark: isDark
                )
            }

            // Build lookup dictionary for fast edge coordinate resolution.
            let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

            // Track explicit pairs so shared-tag edges curve gracefully when overlapping an explicit link.
            var explicitPairs = Set<String>()
            for edge in graph.edges where edge.kind == .explicitLink {
                let a = edge.sourceId.uuidString
                let b = edge.targetId.uuidString
                explicitPairs.insert(a <= b ? "\(a)|\(b)" : "\(b)|\(a)")
            }

            // 3. Draw Edges
            for edge in graph.edges {
                guard let source = nodeById[edge.sourceId],
                      let target = nodeById[edge.targetId] else { continue }

                let p1 = viewport.worldToScreen(source.position, viewportSize: canvasRectSize)
                let p2 = viewport.worldToScreen(target.position, viewportSize: canvasRectSize)

                let isHighlighted: Bool
                let isDimmed: Bool
                if let focusId = activeFocusId {
                    isHighlighted = (edge.sourceId == focusId || edge.targetId == focusId)
                    isDimmed = !isHighlighted
                } else if let selectedId = selectedNoteId {
                    isHighlighted = (edge.sourceId == selectedId || edge.targetId == selectedId)
                    isDimmed = false
                } else {
                    isHighlighted = false
                    isDimmed = false
                }

                drawEdge(
                    edge,
                    from: source,
                    to: target,
                    p1: p1,
                    p2: p2,
                    in: &context,
                    mode: activeMode,
                    zoom: viewport.zoomScale,
                    isHighlighted: isHighlighted,
                    isDimmed: isDimmed,
                    isDark: isDark,
                    explicitPairs: explicitPairs,
                    mindmapParents: mindmapParents
                )
            }

            // 4. Draw Nodes (unfocused first, focused/selected last so labels sit cleanly on top)
            let drawOrder = graph.nodes.sorted { lhs, rhs in
                let lPriority = nodeDrawPriority(lhs.id, selectedId: selectedNoteId, activeFocusId: activeFocusId, focusNeighbors: focusNeighbors)
                let rPriority = nodeDrawPriority(rhs.id, selectedId: selectedNoteId, activeFocusId: activeFocusId, focusNeighbors: focusNeighbors)
                if lPriority != rPriority { return lPriority < rPriority }
                return lhs.id.uuidString < rhs.id.uuidString
            }

            for node in drawOrder {
                let center = viewport.worldToScreen(node.position, viewportSize: canvasRectSize)
                let isSelected = (node.id == selectedNoteId)
                let isHovered = (node.id == hoveredId || node.id == draggingId)
                let isInFocus = activeFocusId == nil || focusNeighbors.contains(node.id)

                if activeMode == .mindmapReady {
                    drawMindmapNode(
                        node,
                        at: center,
                        in: &context,
                        zoom: viewport.zoomScale,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        isDimmed: !isInFocus,
                        isDark: isDark
                    )
                } else {
                    drawCircularNode(
                        node,
                        at: center,
                        in: &context,
                        zoom: viewport.zoomScale,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        isDimmed: !isInFocus,
                        isDark: isDark,
                        showLabel: shouldShowLabel(
                            for: node,
                            isSelected: isSelected,
                            isHovered: isHovered,
                            isNeighbor: activeFocusId != nil && focusNeighbors.contains(node.id),
                            zoom: viewport.zoomScale,
                            totalNodes: graph.nodes.count
                        )
                    )
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                isHoveringMiniCanvas = true
                if controller.draggingNodeId == nil {
                    let hit = controller.viewport.hitTestNode(
                        at: location,
                        nodes: controller.graph.nodes,
                        viewportSize: size,
                        mode: controller.activeVisualizationMode
                    )
                    if controller.hoveredNodeId != hit?.id {
                        controller.hoveredNodeId = hit?.id
                    }
                }
            case .ended:
                isHoveringMiniCanvas = false
                if controller.draggingNodeId == nil {
                    controller.hoveredNodeId = nil
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if let draggingId = controller.draggingNodeId {
                        controller.updateDraggingNode(draggingId, toScreenPoint: value.location)
                    } else if panStartOffset == nil {
                        // Decide on drag start: drag node vs pan canvas
                        if let hitNode = controller.viewport.hitTestNode(
                            at: value.startLocation,
                            nodes: controller.graph.nodes,
                            viewportSize: size,
                            mode: controller.activeVisualizationMode
                        ) {
                            controller.beginDraggingNode(hitNode.id)
                            controller.updateDraggingNode(hitNode.id, toScreenPoint: value.location)
                        } else {
                            panStartOffset = controller.viewport.panOffset
                        }
                    } else if let startOffset = panStartOffset {
                        controller.viewport.panOffset = CGSize(
                            width: startOffset.width + value.translation.width,
                            height: startOffset.height + value.translation.height
                        )
                    }
                }
                .onEnded { _ in
                    if let draggingId = controller.draggingNodeId {
                        #if canImport(AppKit)
                        let optionHeld = NSEvent.modifierFlags.contains(.option)
                        #else
                        let optionHeld = false
                        #endif
                        controller.endDraggingNode(draggingId, keepPinned: optionHeld)
                    }
                    panStartOffset = nil
                }
        )
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { value in
                    if magnificationStartZoom == nil {
                        magnificationStartZoom = controller.viewport.zoomScale
                    }
                    guard let baseZoom = magnificationStartZoom else { return }
                    let targetZoom = GraphViewportTransform.clampedZoom(baseZoom * value.magnification)
                    let anchor = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let deltaFactor = targetZoom / max(GraphViewportTransform.minZoom, controller.viewport.zoomScale)
                    controller.viewport.zoom(by: deltaFactor, around: anchor, viewportSize: size)
                }
                .onEnded { _ in
                    magnificationStartZoom = nil
                }
        )
        .simultaneousGesture(
            SpatialTapGesture(count: 2)
                .onEnded { value in
                    if let hitNode = controller.viewport.hitTestNode(
                        at: value.location,
                        nodes: controller.graph.nodes,
                        viewportSize: size,
                        mode: controller.activeVisualizationMode
                    ) {
                        onSelectNote(hitNode.id)
                        withAnimation(.easeOut(duration: 0.22)) {
                            controller.centerCamera(on: hitNode.id)
                        }
                    } else {
                        withAnimation(.easeOut(duration: 0.22)) {
                            controller.fitToViewport(padding: isMiniMode ? 24 : 56)
                        }
                    }
                }
        )
        .simultaneousGesture(
            SpatialTapGesture(count: 1)
                .onEnded { value in
                    if let hitNode = controller.viewport.hitTestNode(
                        at: value.location,
                        nodes: controller.graph.nodes,
                        viewportSize: size,
                        mode: controller.activeVisualizationMode
                    ) {
                        onSelectNote(hitNode.id)
                    }
                }
        )
    }

    // MARK: - Canvas Drawing Primitives

    private func drawBackgroundDotGrid(
        in context: inout GraphicsContext,
        size: CGSize,
        viewport: GraphViewportTransform,
        isDark: Bool
    ) {
        let baseSpacing: CGFloat = 28.0
        let scaledSpacing = baseSpacing * viewport.zoomScale
        guard scaledSpacing >= 10.0 else { return }

        let dotColor = isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.065)
        let offsetX = (size.width * 0.5 + viewport.panOffset.width).truncatingRemainder(dividingBy: scaledSpacing)
        let offsetY = (size.height * 0.5 + viewport.panOffset.height).truncatingRemainder(dividingBy: scaledSpacing)
        let startX = offsetX < 0 ? offsetX + scaledSpacing : offsetX
        let startY = offsetY < 0 ? offsetY + scaledSpacing : offsetY

        var path = Path()
        let dotRadius: CGFloat = max(0.8, min(1.5, viewport.zoomScale))
        var x = startX
        while x < size.width {
            var y = startY
            while y < size.height {
                path.addEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                y += scaledSpacing
            }
            x += scaledSpacing
        }
        context.fill(path, with: .color(dotColor))
    }

    private func drawRadialGuides(
        in context: inout GraphicsContext,
        size: CGSize,
        viewport: GraphViewportTransform,
        isDark: Bool
    ) {
        let worldCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let screenCenter = viewport.worldToScreen(worldCenter, viewportSize: size)
        let step = max(56.0, min(size.width, size.height) * 0.19) * viewport.zoomScale
        let ringColor = isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.07)

        for ring in 1...3 {
            let r = step * CGFloat(ring)
            let rect = CGRect(x: screenCenter.x - r, y: screenCenter.y - r, width: r * 2, height: r * 2)
            context.stroke(
                Path(ellipseIn: rect),
                with: .color(ringColor),
                style: StrokeStyle(lineWidth: 1, dash: [4, 5])
            )
        }
    }

    private func drawEdge(
        _ edge: GraphEdge,
        from source: GraphNode,
        to target: GraphNode,
        p1: CGPoint,
        p2: CGPoint,
        in context: inout GraphicsContext,
        mode: GraphVisualizationMode,
        zoom: CGFloat,
        isHighlighted: Bool,
        isDimmed: Bool,
        isDark: Bool,
        explicitPairs: Set<String>,
        mindmapParents: [UUID: UUID]
    ) {
        let baseOpacity: Double
        if isHighlighted {
            baseOpacity = edge.kind == .explicitLink ? 0.92 : 0.72
        } else if isDimmed {
            baseOpacity = 0.09
        } else {
            baseOpacity = edge.kind == .explicitLink ? (isDark ? 0.36 : 0.30) : (isDark ? 0.22 : 0.20)
        }

        let strokeColor: Color
        if isHighlighted {
            strokeColor = GraphTheme.accentYellow.opacity(baseOpacity)
        } else if edge.kind == .sharedTag {
            strokeColor = (isDark ? Color.white : Color.secondary).opacity(baseOpacity)
        } else {
            strokeColor = (isDark ? Color.white : Color.black).opacity(baseOpacity)
        }

        let lineWidth: CGFloat
        if isHighlighted {
            lineWidth = edge.kind == .explicitLink ? max(1.6, 2.2 * min(1.3, zoom)) : 1.35
        } else {
            lineWidth = edge.kind == .explicitLink ? max(0.9, 1.25 * min(1.2, zoom)) : 0.95
        }

        var path = Path()
        let isTreeBranch = mode == .mindmapReady && (mindmapParents[edge.targetId] == edge.sourceId || mindmapParents[edge.sourceId] == edge.targetId)

        if mode == .mindmapReady && isTreeBranch {
            // Smooth horizontal S-curve cubic Bezier branch for Mindmap preview
            let midX = (p1.x + p2.x) * 0.5
            path.move(to: p1)
            path.addCurve(
                to: p2,
                control1: CGPoint(x: midX, y: p1.y),
                control2: CGPoint(x: midX, y: p2.y)
            )
        } else if edge.kind == .sharedTag {
            let a = edge.sourceId.uuidString
            let b = edge.targetId.uuidString
            let pairKey = a <= b ? "\(a)|\(b)" : "\(b)|\(a)"
            if explicitPairs.contains(pairKey) {
                // Curve dashed shared-tag edge slightly outward when an explicit link already connects the pair.
                let mid = CGPoint(x: (p1.x + p2.x) * 0.5, y: (p1.y + p2.y) * 0.5)
                let dx = p2.x - p1.x
                let dy = p2.y - p1.y
                let len = max(1.0, hypot(dx, dy))
                let curveOffset: CGFloat = min(28, len * 0.18)
                let control = CGPoint(x: mid.x - (dy / len) * curveOffset, y: mid.y + (dx / len) * curveOffset)
                path.move(to: p1)
                path.addQuadCurve(to: p2, control: control)
            } else {
                path.move(to: p1)
                path.addLine(to: p2)
            }
        } else {
            path.move(to: p1)
            path.addLine(to: p2)
        }

        if edge.kind == .sharedTag {
            context.stroke(
                path,
                with: .color(strokeColor),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [4, 4])
            )
        } else {
            context.stroke(
                path,
                with: .color(strokeColor),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )

            // Subtle directional arrowhead for explicit wiki-links in non-mindmap modes
            if mode != .mindmapReady && !isDimmed && zoom >= 0.55 {
                let dx = p2.x - p1.x
                let dy = p2.y - p1.y
                let dist = hypot(dx, dy)
                let targetRadius = max(6.0, target.radius * zoom) + 3.0
                if dist > targetRadius + 14.0 {
                    let ux = dx / dist
                    let uy = dy / dist
                    let tip = CGPoint(x: p2.x - ux * targetRadius, y: p2.y - uy * targetRadius)
                    let arrowLen: CGFloat = isHighlighted ? 7.5 : 5.5
                    let arrowHalfWidth: CGFloat = isHighlighted ? 3.5 : 2.6
                    let base = CGPoint(x: tip.x - ux * arrowLen, y: tip.y - uy * arrowLen)
                    let left = CGPoint(x: base.x - uy * arrowHalfWidth, y: base.y + ux * arrowHalfWidth)
                    let right = CGPoint(x: base.x + uy * arrowHalfWidth, y: base.y - ux * arrowHalfWidth)

                    var arrow = Path()
                    arrow.move(to: tip)
                    arrow.addLine(to: left)
                    arrow.addLine(to: right)
                    arrow.closeSubpath()
                    context.fill(arrow, with: .color(strokeColor))
                }
            }
        }
    }

    private func drawCircularNode(
        _ node: GraphNode,
        at center: CGPoint,
        in context: inout GraphicsContext,
        zoom: CGFloat,
        isSelected: Bool,
        isHovered: Bool,
        isDimmed: Bool,
        isDark: Bool,
        showLabel: Bool
    ) {
        let opacity = isDimmed ? 0.20 : 1.0
        let radius = max(isMiniMode ? 5.5 : 6.0, node.radius * min(1.65, max(0.55, zoom)))
        let fillColor = GraphTheme.swiftUIColor(hex: node.folderColorHex, opacity: opacity)

        // Apple Notes Golden Yellow focus halo for selected or hovered nodes
        if isSelected || isHovered {
            let haloRadius = radius + (isSelected ? 6.5 : 4.5)
            let haloRect = CGRect(
                x: center.x - haloRadius,
                y: center.y - haloRadius,
                width: haloRadius * 2,
                height: haloRadius * 2
            )
            context.fill(
                Path(ellipseIn: haloRect),
                with: .color(GraphTheme.accentYellow.opacity(isSelected ? 0.28 : 0.20))
            )
            context.stroke(
                Path(ellipseIn: haloRect.insetBy(dx: 1.5, dy: 1.5)),
                with: .color(GraphTheme.accentYellow.opacity(isSelected ? 0.95 : 0.72)),
                lineWidth: isSelected ? 2.2 : 1.5
            )
        }

        // Main node circle
        let nodeRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let circlePath = Path(ellipseIn: nodeRect)
        context.fill(circlePath, with: .color(fillColor))

        // Crisp ring border
        let borderColor = isSelected
            ? GraphTheme.accentYellow
            : (isDark ? Color.white.opacity(0.32 * opacity) : Color.black.opacity(0.18 * opacity))
        context.stroke(circlePath, with: .color(borderColor), lineWidth: isSelected ? 2.0 : 1.0)

        // Subtle pinned / locked center glyph
        if node.isLocked && !isDimmed && radius >= 7.5 {
            let lockText = Text(Image(systemName: "lock.fill"))
                .font(.system(size: max(7, radius * 0.8), weight: .bold))
                .foregroundColor(.white.opacity(0.95))
            context.draw(lockText, at: center, anchor: .center)
        } else if node.isPinned && !isDimmed && radius >= 8.0 {
            let pinDot = CGRect(x: center.x - 2.3, y: center.y - 2.3, width: 4.6, height: 4.6)
            context.fill(Path(ellipseIn: pinDot), with: .color(.white.opacity(0.92)))
        }

        // Crisp title label with subtle pill backing
        if showLabel {
            let maxChars = isMiniMode ? 18 : 28
            let displayText = node.displayTitle.count > maxChars
                ? String(node.displayTitle.prefix(maxChars - 1)) + "…"
                : node.displayTitle
            let fontSize: CGFloat = isMiniMode ? 9.5 : min(13.0, max(9.5, 10.5 * sqrt(zoom)))
            let labelWeight: Font.Weight = (isSelected || isHovered) ? .semibold : .medium
            let textColor: Color = (isSelected || isHovered)
                ? (isDark ? .white : .black)
                : (isDark ? Color.white.opacity(0.86 * opacity) : Color.black.opacity(0.82 * opacity))

            let resolved = context.resolve(
                Text(displayText)
                    .font(.system(size: fontSize, weight: labelWeight))
                    .foregroundColor(textColor)
            )
            let textSize = resolved.measure(in: CGSize(width: 220, height: 30))
            let labelY = center.y + radius + 5.0 + textSize.height * 0.5
            let pillRect = CGRect(
                x: center.x - textSize.width * 0.5 - 5,
                y: labelY - textSize.height * 0.5 - 2,
                width: textSize.width + 10,
                height: textSize.height + 4
            )
            let pillFill = isDark
                ? Color.black.opacity(isSelected || isHovered ? 0.72 : 0.45 * opacity)
                : Color.white.opacity(isSelected || isHovered ? 0.88 : 0.70 * opacity)
            context.fill(Path(roundedRect: pillRect, cornerRadius: 5), with: .color(pillFill))
            if isSelected {
                context.stroke(
                    Path(roundedRect: pillRect, cornerRadius: 5),
                    with: .color(GraphTheme.accentYellow.opacity(0.65)),
                    lineWidth: 0.9
                )
            }
            context.draw(resolved, at: CGPoint(x: center.x, y: labelY), anchor: .center)
        }
    }

    private func drawMindmapNode(
        _ node: GraphNode,
        at center: CGPoint,
        in context: inout GraphicsContext,
        zoom: CGFloat,
        isSelected: Bool,
        isHovered: Bool,
        isDimmed: Bool,
        isDark: Bool
    ) {
        let opacity = isDimmed ? 0.22 : 1.0
        let scale = min(1.35, max(0.65, zoom))
        let maxChars = 24
        let displayText = node.displayTitle.count > maxChars
            ? String(node.displayTitle.prefix(maxChars - 1)) + "…"
            : node.displayTitle

        let fontSize = 11.5 * scale
        let resolved = context.resolve(
            Text(displayText)
                .font(.system(size: fontSize, weight: (isSelected || node.hierarchyDepth == 0) ? .semibold : .medium))
                .foregroundColor((isDark ? Color.white : Color.black).opacity(opacity))
        )
        let textSize = resolved.measure(in: CGSize(width: 220, height: 32))
        let cardW = max(92 * scale, textSize.width + 26 * scale)
        let cardH = max(28 * scale, textSize.height + 12 * scale)
        let cardRect = CGRect(x: center.x - cardW * 0.5, y: center.y - cardH * 0.5, width: cardW, height: cardH)
        let cardPath = Path(roundedRect: cardRect, cornerRadius: 8 * scale)

        let cardFill = isDark
            ? Color(white: 0.16).opacity(0.95 * opacity)
            : Color.white.opacity(0.96 * opacity)
        context.fill(cardPath, with: .color(cardFill))

        // Left folder accent stripe inside the mindmap card
        let accentColor = GraphTheme.swiftUIColor(hex: node.folderColorHex, opacity: opacity)
        let stripeRect = CGRect(x: cardRect.minX + 3.5, y: cardRect.minY + 4.5, width: 3.5, height: max(4, cardRect.height - 9))
        context.fill(Path(roundedRect: stripeRect, cornerRadius: 2), with: .color(accentColor))

        let borderColor = (isSelected || isHovered)
            ? GraphTheme.accentYellow.opacity(0.95)
            : (isDark ? Color.white.opacity(0.18 * opacity) : Color.black.opacity(0.14 * opacity))
        context.stroke(cardPath, with: .color(borderColor), lineWidth: (isSelected || isHovered) ? 2.0 : 1.0)

        context.draw(resolved, at: CGPoint(x: center.x + 3, y: center.y), anchor: .center)
    }

    private func shouldShowLabel(
        for node: GraphNode,
        isSelected: Bool,
        isHovered: Bool,
        isNeighbor: Bool,
        zoom: CGFloat,
        totalNodes: Int
    ) -> Bool {
        if isSelected || isHovered || isNeighbor { return true }
        if isMiniMode { return totalNodes <= 9 }
        if zoom >= 0.72 { return true }
        if zoom >= 0.48 && (node.degree >= 2 || node.isPinned) { return true }
        return false
    }

    private func nodeDrawPriority(
        _ id: UUID,
        selectedId: UUID?,
        activeFocusId: UUID?,
        focusNeighbors: Set<UUID>
    ) -> Int {
        if id == activeFocusId { return 3 }
        if id == selectedId { return 2 }
        if focusNeighbors.contains(id) { return 1 }
        return 0
    }

    // MARK: - HUD Overlays

    private func fullModeHUD(size: CGSize) -> some View {
        ZStack {
            // Top-left floating hover card
            if let hoveredId = controller.hoveredNodeId,
               let hovered = controller.graph.node(for: hoveredId) {
                VStack {
                    HStack {
                        hoverInfoCard(for: hovered)
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
                .allowsHitTesting(false)
            }

            // Bottom stats + zoom controls
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    // Bottom-left stats & Mindmap Phase 2 badge
                    HStack(spacing: 8) {
                        Label("\(controller.graph.nodes.count) notes", systemImage: "doc.text")
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Label("\(controller.graph.explicitEdgeCount) links", systemImage: "link")
                        if controller.graph.sharedTagEdgeCount > 0 {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Label("\(controller.graph.sharedTagEdgeCount) tag links", systemImage: "number")
                        }
                        if let badge = visualizationMode.badgeText {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(GraphTheme.accentYellow.opacity(0.20)))
                                .foregroundStyle(GraphTheme.accentYellow)
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

                    Spacer()

                    // Bottom-right Zoom Controls
                    HStack(spacing: 2) {
                        Button {
                            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                            withAnimation(.easeOut(duration: 0.14)) {
                                controller.viewport.zoom(by: 0.82, around: center, viewportSize: size)
                            }
                        } label: {
                            Image(systemName: "minus")
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help("Zoom Out")

                        Text("\(Int((controller.viewport.zoomScale * 100).rounded()))%")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .frame(minWidth: 42)
                            .foregroundStyle(.secondary)

                        Button {
                            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                            withAnimation(.easeOut(duration: 0.14)) {
                                controller.viewport.zoom(by: 1.22, around: center, viewportSize: size)
                            }
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help("Zoom In")

                        Divider()
                            .frame(height: 14)
                            .padding(.horizontal, 2)

                        Button {
                            withAnimation(.easeOut(duration: 0.22)) {
                                controller.fitToViewport(padding: 56)
                            }
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10.5))
                                .frame(width: 24, height: 22)
                        }
                        .buttonStyle(.plain)
                        .help("Fit Graph to View")
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                }
                .padding(12)
            }
        }
    }

    private func hoverInfoCard(for node: GraphNode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(GraphTheme.swiftUIColor(hex: node.folderColorHex))
                    .frame(width: 8, height: 8)
                Text(node.displayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                if node.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(GraphTheme.accentYellow)
                }
                if node.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(GraphTheme.accentYellow)
                }
            }

            HStack(spacing: 8) {
                Text(node.folderName)
                Text("·")
                Text("\(node.outDegree) out / \(node.inDegree) in")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)

            if !node.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(node.tags.prefix(4), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(GraphTheme.accentYellow)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(GraphTheme.accentYellow.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }

    private var miniModeHUD: some View {
        ZStack {
            if controller.graph.nodes.count == 1 {
                VStack {
                    Spacer()
                    Text("Link with [[Note Title]] to grow graph")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 6)
                }
                .allowsHitTesting(false)
            }

            if isHoveringMiniCanvas && !controller.graph.isEmpty {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            controller.resetAndReheat(centerNoteId: selectedNoteId)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(5)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Re-center Mini Graph")
                    }
                    Spacer()
                }
                .padding(6)
            }
        }
    }

    private var emptyGraphOverlay: some View {
        VStack(spacing: 8) {
            Image(systemName: "circle.hexagongrid")
                .font(.system(size: isMiniMode ? 22 : 34, weight: .light))
                .foregroundStyle(GraphTheme.accentYellow.opacity(0.75))
            Text(isMiniMode ? "No connected notes" : "No Notes Match Graph Filters")
                .font(.system(size: isMiniMode ? 11.5 : 14, weight: .semibold))
                .foregroundStyle(.secondary)
            if !isMiniMode && (folderFilterId != nil || !searchQuery.isEmpty || isLocalScope) {
                Button("Reset Filters") {
                    folderFilterId = nil
                    searchQuery = ""
                    isLocalScope = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding()
    }

    // MARK: - Helpers

    private func triggerRebuild(preservePositions: Bool, fitCamera: Bool) {
        controller.rebuild(
            notes: notes,
            folders: folders,
            links: links,
            selectedNoteId: selectedNoteId,
            isLocalScope: isLocalScope,
            localDepth: localDepth,
            includeSharedTagEdges: includeSharedTagEdges,
            folderFilterId: folderFilterId,
            searchQuery: searchQuery,
            visualizationMode: isMiniMode ? .forceGraph : visualizationMode,
            preservePositions: preservePositions,
            fitCamera: fitCamera
        )
    }

    private var canvasBackground: some View {
        Group {
            if isMiniMode {
                Color.clear
            } else {
                surfaceBackgroundColor
            }
        }
    }

    private var surfaceBackgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.12)
            : Color(red: 0.985, green: 0.982, blue: 0.968)
    }

    private var toolbarBackgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.155)
            : Color(red: 0.965, green: 0.960, blue: 0.945)
    }
}

// MARK: - Non-Blocking AppKit Scroll Wheel Zoom Monitor

#if canImport(AppKit)
/// Transparent local scroll-wheel monitor scoped cleanly to this view's bounds so scroll zooming never conflicts with SwiftUI drags or taps.
private struct GraphScrollWheelMonitor: NSViewRepresentable {
    let onScroll: (CGFloat, CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScroll: onScroll)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onScroll = onScroll
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var onScroll: (CGFloat, CGPoint) -> Void
        private weak var targetView: NSView?
        private var monitor: Any?

        init(onScroll: @escaping (CGFloat, CGPoint) -> Void) {
            self.onScroll = onScroll
        }

        deinit {
            detach()
        }

        func attach(to view: NSView) {
            targetView = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,
                      let view = self.targetView,
                      let window = view.window,
                      event.window === window else {
                    return event
                }
                let pointInView = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(pointInView) else {
                    return event
                }
                let delta = event.scrollingDeltaY
                if abs(delta) > 0.01 {
                    // Convert AppKit bottom-left Y to SwiftUI top-left Y
                    let swiftUIPoint = CGPoint(x: pointInView.x, y: view.bounds.height - pointInView.y)
                    self.onScroll(delta, swiftUIPoint)
                    return nil
                }
                return event
            }
        }

        func detach() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            targetView = nil
        }
    }
}
#else
private struct GraphScrollWheelMonitor: View {
    let onScroll: (CGFloat, CGPoint) -> Void
    var body: some View { Color.clear }
}
#endif
