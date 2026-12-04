import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace
import AexusStudy

@MainActor
extension AppState {
    // MARK: Forwarded SidebarStore Properties (Zero-Broadcast Decoupling)
    public var activeSidebarTab: SidebarActivityTab {
        get { sidebarStore.activeSidebarTab }
        set {
            if sidebarStore.activeSidebarTab != newValue {
                sidebarStore.activeSidebarTab = newValue
            }
        }
    }

    public var centerMode: WorkspaceCenterMode {
        get { sidebarStore.centerMode }
        set {
            if sidebarStore.centerMode != newValue {
                sidebarStore.centerMode = newValue
            }
        }
    }

    public var isSidebarPanelExpanded: Bool {
        get { sidebarStore.isSidebarPanelExpanded }
        set {
            if sidebarStore.isSidebarPanelExpanded != newValue {
                sidebarStore.isSidebarPanelExpanded = newValue
            }
        }
    }

    public var explorerScope: ExplorerScope {
        get { sidebarStore.explorerScope }
        set {
            if sidebarStore.explorerScope != newValue {
                sidebarStore.explorerScope = newValue
            }
        }
    }

    public var isSplitNotesListVisible: Bool {
        get { sidebarStore.isSplitNotesListVisible }
        set {
            if sidebarStore.isSplitNotesListVisible != newValue {
                sidebarStore.isSplitNotesListVisible = newValue
            }
        }
    }

    public var selectedAttachmentKindFilter: AttachmentKind? {
        get { sidebarStore.selectedAttachmentKindFilter }
        set {
            if sidebarStore.selectedAttachmentKindFilter != newValue {
                sidebarStore.selectedAttachmentKindFilter = newValue
            }
        }
    }

    public var selectedDestination: SidebarDestination {
        get { sidebarStore.selectedDestination }
        set {
            if sidebarStore.selectedDestination != newValue {
                sidebarStore.selectedDestination = newValue
            }
        }
    }

    public var viewMode: WorkspaceViewMode {
        get { sidebarStore.viewMode }
        set {
            if sidebarStore.viewMode != newValue {
                sidebarStore.viewMode = newValue
            }
        }
    }

    public var selectedTags: Set<String> {
        get { sidebarStore.selectedTags }
        set {
            if sidebarStore.selectedTags != newValue {
                sidebarStore.selectedTags = newValue
            }
        }
    }

    public var searchQuery: String {
        get { sidebarStore.searchQuery }
        set {
            if sidebarStore.searchQuery != newValue {
                sidebarStore.searchQuery = newValue
            }
        }
    }

    public var activeSearchFilters: Set<SearchFilter> {
        get { sidebarStore.activeSearchFilters }
        set {
            if sidebarStore.activeSearchFilters != newValue {
                sidebarStore.activeSearchFilters = newValue
            }
        }
    }

    public var searchInCurrentFolderOnly: Bool {
        get { sidebarStore.searchInCurrentFolderOnly }
        set {
            if sidebarStore.searchInCurrentFolderOnly != newValue {
                sidebarStore.searchInCurrentFolderOnly = newValue
            }
        }
    }

    public var searchResults: [SearchResult] {
        get { sidebarStore.searchResults }
        set {
            if sidebarStore.searchResults != newValue {
                sidebarStore.searchResults = newValue
            }
        }
    }

    public var searchFocusToken: UUID {
        get { sidebarStore.searchFocusToken }
        set {
            if sidebarStore.searchFocusToken != newValue {
                sidebarStore.searchFocusToken = newValue
            }
        }
    }

    public var shouldFocusSearchField: Bool {
        get { sidebarStore.shouldFocusSearchField }
        set {
            if sidebarStore.shouldFocusSearchField != newValue {
                sidebarStore.shouldFocusSearchField = newValue
            }
        }
    }

    public var selectedNoteId: UUID? {
        get { sidebarStore.selectedNoteId }
        set {
            if sidebarStore.selectedNoteId != newValue {
                sidebarStore.selectedNoteId = newValue
            }
        }
    }

    public var selectedNoteIds: Set<UUID> {
        get { sidebarStore.selectedNoteIds }
        set {
            if sidebarStore.selectedNoteIds != newValue {
                sidebarStore.selectedNoteIds = newValue
            }
        }
    }

    public var isTemplatePickerPresented: Bool {
        get { sidebarStore.isTemplatePickerPresented }
        set {
            if sidebarStore.isTemplatePickerPresented != newValue {
                sidebarStore.isTemplatePickerPresented = newValue
            }
        }
    }

    public var visualCanvasSubMode: VisualCanvasSubMode {
        get { sidebarStore.visualCanvasSubMode }
        set {
            if sidebarStore.visualCanvasSubMode != newValue {
                sidebarStore.visualCanvasSubMode = newValue
            }
        }
    }

    public var isGlobalSearchPresented: Bool {
        get { sidebarStore.isGlobalSearchPresented }
        set {
            if sidebarStore.isGlobalSearchPresented != newValue {
                sidebarStore.isGlobalSearchPresented = newValue
            }
        }
    }

    public var isOnboardingPresented: Bool {
        get { sidebarStore.isOnboardingPresented }
        set {
            if sidebarStore.isOnboardingPresented != newValue {
                sidebarStore.isOnboardingPresented = newValue
            }
        }
    }

    public var isShortcutCheatSheetPresented: Bool {
        get { sidebarStore.isShortcutCheatSheetPresented }
        set {
            if sidebarStore.isShortcutCheatSheetPresented != newValue {
                sidebarStore.isShortcutCheatSheetPresented = newValue
            }
        }
    }

}
