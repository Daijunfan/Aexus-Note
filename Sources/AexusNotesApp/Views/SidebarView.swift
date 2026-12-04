import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

/// VS Code-ergonomics Activity Rail + collapsible, 120Hz locally-resizable Sidebar Panel container
/// rendered on luminous macOS Light Paper tonal surfaces.
public struct SidebarView: View {
    public let appState: AppState
    public let availableWorkspaceWidth: CGFloat?
    private let graphSession: KnowledgeGraphSession
    @ObservedObject private var sidebarStore: SidebarStore

    @AppStorage("aexus.sidebarPanelWidth.v4") private var persistedPanelWidth: Double = 286
    @State private var livePanelWidth: CGFloat? = nil
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringResizeHandle: Bool = false
    @State private var isDraggingResizeHandle: Bool = false

    private let baseMinPanelWidth: CGFloat = 252
    private let baseMaxPanelWidth: CGFloat = 600

    public init(appState: AppState, graphSession: KnowledgeGraphSession, availableWorkspaceWidth: CGFloat? = nil) {
        self.appState = appState
        self.graphSession = graphSession
        self.availableWorkspaceWidth = availableWorkspaceWidth
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var zoomWidthFactor: CGFloat {
        max(0.85, min(1.30, 1.0 + (sidebarStore.uiZoomScale - 1.0) * 0.45))
    }

    private var effectiveMinPanelWidth: CGFloat {
        let zoomedMin = round((isNarrowCanvas ? 212 : baseMinPanelWidth) * min(1.25, zoomWidthFactor))
        guard let availableWorkspaceWidth else { return zoomedMin }
        return min(zoomedMin, max(240, floor(availableWorkspaceWidth - activityRailWidth - 2 - 360)))
    }

    private var effectiveMaxPanelWidth: CGFloat {
        let zoomedMax = round(baseMaxPanelWidth * min(1.25, zoomWidthFactor))
        guard let availableWorkspaceWidth else { return zoomedMax }
        let roomForPanel = isNarrowCanvas
            ? floor(availableWorkspaceWidth * 0.26)
            : availableWorkspaceWidth - activityRailWidth - 2 - 360
        return max(effectiveMinPanelWidth, min(zoomedMax, floor(roomForPanel)))
    }

    private var isNarrowCanvas: Bool {
        guard let availableWorkspaceWidth, availableWorkspaceWidth < 1040 else { return false }
        return sidebarStore.activeSidebarTab == .mindmap
            || sidebarStore.activeSidebarTab == .drawio
            || sidebarStore.activeSidebarTab == .graph
    }

    private var clampedPanelWidth: CGFloat {
        let raw = livePanelWidth ?? round(CGFloat(persistedPanelWidth) * zoomWidthFactor)
        return min(max(raw, effectiveMinPanelWidth), effectiveMaxPanelWidth)
    }

    private var activityRailWidth: CGFloat {
        ActivityRailView.width(forZoomScale: sidebarStore.uiZoomScale)
    }

    public var body: some View {
        HStack(spacing: 0) {
            ActivityRailView(appState: appState)
                .frame(width: activityRailWidth)

            HairlineDivider(axis: .vertical)

            if sidebarStore.isSidebarPanelExpanded {
                ZStack(alignment: .trailing) {
                    activeSidebarPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(AppleNotesTheme.sidebarBackground)

                    resizeHandle
                }
                .frame(width: clampedPanelWidth)
                .clipped()
                .transition(.move(edge: .leading).combined(with: .opacity))

                HairlineDivider(axis: .vertical)
            }
        }
        .animation(AexusMotion.panelSpring, value: sidebarStore.isSidebarPanelExpanded)
    }

    @ViewBuilder
    private var activeSidebarPanel: some View {
        switch sidebarStore.activeSidebarTab {
        case .explorer, .workspace:
            if sidebarStore.explorerScope == .tree {
                PageLibrarySidebarPanel(appState: appState)
            } else {
                ExplorerSidebarPanel(appState: appState)
            }
        case .study:
            StudySidebarHostView(appState: appState)
        case .mindmap, .drawio, .graph:
            VisualCanvasSidebarPanel(appState: appState, graphSession: graphSession)
        case .tagsAndSmart:
            TagsAndSmartSidebarPanel(appState: appState)
        case .attachments:
            AttachmentsSidebarPanel(appState: appState)
        case .trash:
            TrashSidebarPanel(appState: appState)
        }
    }

    private var resizeHandle: some View {
        ZStack(alignment: .trailing) {
            Color.clear
                .frame(width: 8)
            Rectangle()
                .fill(
                    isDraggingResizeHandle
                        ? sidebarStore.accentColor.opacity(0.55)
                        : (isHoveringResizeHandle ? AppleNotesTheme.hairlineDivider : Color.clear)
                )
                .frame(width: 3)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHoveringResizeHandle {
                NSCursor.resizeLeftRight.push()
            } else if !hovering && isHoveringResizeHandle {
                NSCursor.pop()
            }
            isHoveringResizeHandle = hovering
        }
        .onDisappear {
            if isHoveringResizeHandle {
                NSCursor.pop()
                isHoveringResizeHandle = false
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = clampedPanelWidth
                        isDraggingResizeHandle = true
                    }
                    let base = dragStartWidth ?? clampedPanelWidth
                    let proposed = base + value.translation.width
                    let clamped = min(max(proposed, effectiveMinPanelWidth), effectiveMaxPanelWidth)
                    livePanelWidth = round(clamped)
                }
                .onEnded { _ in
                    if let finalWidth = livePanelWidth {
                        let normalizedBase = round(finalWidth / max(1.0, zoomWidthFactor))
                        persistedPanelWidth = Double(min(max(normalizedBase, baseMinPanelWidth), baseMaxPanelWidth))
                    }
                    livePanelWidth = nil
                    dragStartWidth = nil
                    isDraggingResizeHandle = false
                }
        )
    }
}
