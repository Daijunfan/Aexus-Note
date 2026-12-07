import SwiftUI
import AexusCore

/// Lean filtered-scope Explorer sidebar panel (All Notes / Quick Notes / Locked Notes).
/// The default `.tree` scope is rendered directly by `PageLibrarySidebarPanel`, so this view
/// hosts only the calm scope header + `NotesListView` with zero GeometryReader scroll overhead.
public struct ExplorerSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    public var body: some View {
        let z = sidebarStore.uiZoomScale
        let accent = sidebarStore.accessibleAccentColor

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 6) {
                Text(L10n.t("笔记", "Notes"))
                    .font(.system(size: 16 * z, weight: .bold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    appState.createNewNote(isQuickNote: sidebarStore.explorerScope == .quick)
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13.5 * z, weight: .medium))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 7, showHoverBackground: true))
                .aexusPointingHand()
                .help(L10n.t("新建笔记", "New Note"))
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // Active Scope Banner + Back to Tree
            HStack(spacing: 6) {
                Image(systemName: scopeIcon)
                    .font(.system(size: 11 * z, weight: .semibold))
                    .foregroundStyle(accent)

                Text(scopeTitle)
                    .font(.system(size: 11.5 * z, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    appState.sidebarStore.explorerScope = .tree
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "folder")
                            .font(.system(size: 10.5 * z, weight: .medium))
                        Text(L10n.t("返回目录", "Tree"))
                            .font(.system(size: 11 * z, weight: .medium))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(accent.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .aexusPointingHand()
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            HairlineDivider(axis: .horizontal)

            NotesListView(appState: appState, isEmbeddedInSidebar: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
    }

    private var scopeTitle: String {
        switch sidebarStore.explorerScope {
        case .tree: return L10n.t("目录", "Tree")
        case .all: return L10n.t("全部笔记", "All Notes")
        case .quick: return L10n.t("快速笔记", "Quick Notes")
        case .locked: return L10n.t("已加密", "Locked Notes")
        }
    }

    private var scopeIcon: String {
        switch sidebarStore.explorerScope {
        case .tree: return "folder"
        case .all: return "doc.text"
        case .quick: return "bolt.fill"
        case .locked: return "lock.fill"
        }
    }
}
