import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace

/// VS Code-ergonomics Activity Rail + collapsible, 120Hz locally-resizable Sidebar Panel container
/// rendered on luminous macOS Light Paper tonal surfaces.
public struct SidebarView: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    @AppStorage("aexus.sidebarPanelWidth.v4") private var persistedPanelWidth: Double = 332
    @State private var livePanelWidth: CGFloat? = nil
    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHoveringResizeHandle: Bool = false
    @State private var isDraggingResizeHandle: Bool = false

    private let baseMinPanelWidth: CGFloat = 290
    private let baseMaxPanelWidth: CGFloat = 600

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var zoomWidthFactor: CGFloat {
        1.0 + max(0, sidebarStore.uiZoomScale - 1.0) * 0.45
    }

    private var effectiveMinPanelWidth: CGFloat {
        round(baseMinPanelWidth * min(1.25, zoomWidthFactor))
    }

    private var effectiveMaxPanelWidth: CGFloat {
        round(baseMaxPanelWidth * min(1.25, zoomWidthFactor))
    }

    private var clampedPanelWidth: CGFloat {
        let raw = livePanelWidth ?? round(CGFloat(persistedPanelWidth) * zoomWidthFactor)
        return min(max(raw, effectiveMinPanelWidth), effectiveMaxPanelWidth)
    }

    private var activityRailWidth: CGFloat {
        round(50 * min(1.15, max(1.0, sidebarStore.uiZoomScale)))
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
        case .study:
            StudySidebarHostView(appState: appState)
        case .workspace:
            BlockWorkspaceSidebarHostView(appState: appState)
        case .mindmap:
            MindMapSidebarHostView(appState: appState)
        case .tagsAndSmart:
            TagsAndSmartSidebarPanel(appState: appState)
        case .attachments:
            AttachmentsSidebarPanel(appState: appState)
        case .graph:
            GraphSidebarPanel(appState: appState)
        case .drawio:
            DrawioSidebarPanel(appState: appState)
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
