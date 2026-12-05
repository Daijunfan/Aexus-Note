import SwiftUI
import AexusCore
import AexusStudy
import AexusWorkspace

// MARK: - Study Studio and Block Workspace

public struct StudySidebarHostView: View {
    public var appState: AppState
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
    public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        StudyStudioWorkspaceView(
            store: appState.studyStore,
            accentColor: appState.accentColor,
            accentHex: sidebarStore.snapshot.accentHex,
            uiZoomScale: sidebarStore.uiZoomScale
        )
        .onAppear {
            appState.studyStore.bootstrapIfNeeded()
        }
    }
}

public struct BlockWorkspaceStudioHostView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @Environment(\.colorScheme) private var colorScheme

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    public var body: some View {
        BlockWorkspaceStudioView(
            store: appState.blockWorkspaceStore,
            availableNotes: appState.availableNoteTuples,
            accentColor: WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme),
            accentHex: colorScheme == .dark ? "#0A84FF" : "#007AFF",
            uiZoomScale: sidebarStore.uiZoomScale,
            recentNotes: {
                appState.activeNoteSummaries.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(8).map { note in
                    let title = appState.liveNoteTitle(for: note.id) ?? note.title
                    return (note.id, title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : title, note.updatedAt)
                }
            },
            folder: appState.pageLibraryFolderContents,
            breadcrumbs: appState.pageBreadcrumbs(pageId:),
            childPages: appState.pageChildren(pageId:),
            openDestination: appState.openPageDestination,
            openHome: { appState.openBlockWorkspace() }
        )
        .onAppear {
            appState.blockWorkspaceStore.bootstrapIfNeeded()
        }
    }
}
