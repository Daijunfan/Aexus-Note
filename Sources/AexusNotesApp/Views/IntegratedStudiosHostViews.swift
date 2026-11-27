import SwiftUI
import AexusCore
import AexusStudy
import AexusWorkspace
import AexusGraph

// MARK: - Live Host Bridges for Study Studio (MarginNote), Block Workspace (Notion) & MindMap Studio (XMind)

public struct StudySidebarHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        StudySidebarPanel(
            store: appState.studyStore,
            accentColor: sidebarStore.accentColor,
            accentHex: sidebarStore.snapshot.accentHex,
            uiZoomScale: sidebarStore.uiZoomScale
        ) {
            if sidebarStore.centerMode != .studyStudio {
                sidebarStore.centerMode = .studyStudio
            }
        }
        .onAppear {
            appState.studyStore.bootstrapIfNeeded()
        }
    }
}

public struct StudyStudioHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        StudyStudioWorkspaceView(
            store: appState.studyStore,
            accentColor: appState.accentColor,
            accentHex: sidebarStore.snapshot.accentHex
        )
        .onAppear {
            appState.studyStore.bootstrapIfNeeded()
        }
    }
}

public struct BlockWorkspaceSidebarHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        BlockWorkspaceSidebarPanel(
            store: appState.blockWorkspaceStore,
            uiZoomScale: sidebarStore.uiZoomScale,
            accentColor: sidebarStore.accentColor
        ) {
            if sidebarStore.centerMode != .blockWorkspace {
                sidebarStore.centerMode = .blockWorkspace
            }
        }
        .onAppear {
            appState.blockWorkspaceStore.bootstrapIfNeeded()
        }
    }
}

public struct BlockWorkspaceStudioHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @Environment(\.colorScheme) private var colorScheme

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        BlockWorkspaceStudioView(
            store: appState.blockWorkspaceStore,
            availableNotes: appState.availableNoteTuples,
            accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
            accentHex: colorScheme == .dark ? "#0A84FF" : "#007AFF"
        )
        .onAppear {
            appState.blockWorkspaceStore.bootstrapIfNeeded()
        }
    }
}

public struct MindMapSidebarHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        MindMapSidebarPanel(
            store: appState.mindMapStore,
            availableNotes: appState.readableActiveNotes,
            accentColor: sidebarStore.accentColor,
            accentHex: sidebarStore.snapshot.accentHex,
            uiZoomScale: sidebarStore.uiZoomScale
        ) {
            if sidebarStore.centerMode != .mindmapStudio {
                sidebarStore.centerMode = .mindmapStudio
            }
        }
        .onAppear {
            appState.mindMapStore.bootstrapIfNeeded()
        }
    }
}

public struct MindMapStudioHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        MindMapStudioWorkspaceView(
            store: appState.mindMapStore,
            availableNotes: appState.readableActiveNotes,
            accentColor: appState.accentColor,
            accentHex: sidebarStore.snapshot.accentHex
        )
        .onAppear {
            appState.mindMapStore.bootstrapIfNeeded()
        }
    }
}
