import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace

/// VS Code-ergonomics Activity Rail + collapsible, 120Hz locally-resizable Sidebar Panel container
/// rendered on luminous macOS Light Paper tonal surfaces.
public struct SidebarView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    @AppStorage("aexus.sidebarPanelWidth") private var persistedPanelWidth: Double = 264
    @State private var livePanelWidth: CGFloat? = nil
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringResizeHandle: Bool = false
    @State private var isDraggingResizeHandle: Bool = false

    private let minPanelWidth: CGFloat = 210
    private let maxPanelWidth: CGFloat = 380

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var clampedPanelWidth: CGFloat {
        let raw = livePanelWidth ?? CGFloat(persistedPanelWidth)
        return min(max(raw, minPanelWidth), maxPanelWidth)
    }

    public var body: some View {
        HStack(spacing: 0) {
            ActivityRailView(appState: appState)
                .frame(width: 54)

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

                HairlineDivider(axis: .vertical)
            }
        }
    }

    @ViewBuilder
    private var activeSidebarPanel: some View {
        switch sidebarStore.activeSidebarTab {
        case .explorer:
            ExplorerSidebarPanel(appState: appState)
        case .search:
            SearchSidebarPanel(appState: appState)
        case .tasks:
            WorkspaceSidebarPanel(
                appState: appState,
                sidebarStore: sidebarStore,
                workspaceStore: appState.workspaceStore
            )
        case .tagsAndSmart:
            TagsAndSmartSidebarPanel(appState: appState)
        case .attachments:
            AttachmentsSidebarPanel(appState: appState)
        case .graph:
            GraphSidebarPanel(appState: appState)
        case .trash:
            TrashSidebarPanel(appState: appState)
        }
    }

    private var resizeHandle: some View {
        Rectangle()
            .fill(
                isDraggingResizeHandle
                    ? sidebarStore.accentColor.opacity(0.45)
                    : (isHoveringResizeHandle ? AppleNotesTheme.hairlineDivider : Color.clear)
            )
            .frame(width: 4)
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
                        let clamped = min(max(proposed, minPanelWidth), maxPanelWidth)
                        livePanelWidth = round(clamped)
                    }
                    .onEnded { _ in
                        if let finalWidth = livePanelWidth {
                            persistedPanelWidth = Double(finalWidth)
                        }
                        livePanelWidth = nil
                        dragStartWidth = nil
                        isDraggingResizeHandle = false
                    }
            )
    }
}
