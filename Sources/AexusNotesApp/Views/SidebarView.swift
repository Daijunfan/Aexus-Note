import SwiftUI
import AppKit
import AexusCore

/// VS Code-ergonomics Activity Rail + collapsible, resizable Sidebar Panel container
/// rendered on luminous macOS Light Paper tonal surfaces.
public struct SidebarView: View {
    @ObservedObject public var appState: AppState

    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringResizeHandle: Bool = false
    @State private var isDraggingResizeHandle: Bool = false

    private let minPanelWidth: CGFloat = 210
    private let maxPanelWidth: CGFloat = 380

    public init(appState: AppState) {
        self.appState = appState
    }

    private var clampedPanelWidth: CGFloat {
        min(max(appState.sidebarPanelWidth, minPanelWidth), maxPanelWidth)
    }

    public var body: some View {
        HStack(spacing: 0) {
            ActivityRailView(appState: appState)
                .frame(width: 48)

            HairlineDivider(axis: .vertical)

            if appState.isSidebarPanelExpanded {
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
        switch appState.activeSidebarTab {
        case .explorer:
            ExplorerSidebarPanel(appState: appState)
        case .search:
            SearchSidebarPanel(appState: appState)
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
                    ? appState.accentColor.opacity(0.45)
                    : (isHoveringResizeHandle ? AppleNotesTheme.hairlineDivider.opacity(1.8) : Color.clear)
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
                            dragStartWidth = appState.sidebarPanelWidth
                            isDraggingResizeHandle = true
                        }
                        let base = dragStartWidth ?? appState.sidebarPanelWidth
                        let proposed = base + value.translation.width
                        appState.sidebarPanelWidth = min(max(proposed, minPanelWidth), maxPanelWidth)
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        isDraggingResizeHandle = false
                    }
            )
    }
}
