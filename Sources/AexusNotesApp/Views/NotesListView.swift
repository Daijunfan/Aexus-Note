import SwiftUI
import AexusCore

/// Crisp, high-performance virtualized note list for filtered Explorer scopes
/// (All Notes / Quick Notes / Locked Notes).
public struct NotesListView: View {
    public let appState: AppState
    public let isEmbeddedInSidebar: Bool
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    @State private var filterText: String = ""
    @State private var hoveredNoteId: UUID?

    public init(appState: AppState, isEmbeddedInSidebar: Bool = true) {
        self.appState = appState
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    private var displayedNotes: [NoteSummary] {
        let base: [NoteSummary]
        switch sidebarStore.explorerScope {
        case .quick:
            base = appState.activeNoteSummaries.filter(\.isQuickNote)
        case .locked:
            base = appState.activeNoteSummaries.filter(\.isLocked)
        case .all, .tree:
            base = appState.activeNoteSummaries
        }
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.lowercased().contains(q) || $0.snippet.lowercased().contains(q)
        }
    }

    public var body: some View {
        let z = sidebarStore.uiZoomScale
        let accent = sidebarStore.accessibleAccentColor

        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11 * z))
                    .foregroundStyle(AppleNotesTheme.tertiaryText)
                TextField(L10n.t("筛选笔记…", "Filter notes…"), text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12 * z))
                if !filterText.isEmpty {
                    Button { filterText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11 * z))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppleNotesTheme.secondarySurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            if displayedNotes.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "doc.text")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                    Text(L10n.t("暂无匹配笔记", "No matching notes"))
                        .font(.system(size: 12.5 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(displayedNotes) { note in
                            noteRow(note, accent: accent, z: z)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { sidebarStore.notesListVisibleOrderedIds = { [self] in displayedNotes.map(\.id) } }
        .onDisappear { sidebarStore.notesListVisibleOrderedIds = nil }
    }

    private func noteRow(_ note: NoteSummary, accent: Color, z: CGFloat) -> some View {
        let isSelected = sidebarStore.selectedNoteId == note.id
        let isHovered = hoveredNoteId == note.id

        return Button {
            appState.navigateToNote(id: note.id)
            appState.retainSidebarFocusAfterAction()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9 * z))
                            .foregroundStyle(accent)
                    }
                    if note.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5 * z))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    Text(note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title)
                        .font(.system(size: 12.5 * z, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                }
                if !note.isLocked, !note.snippet.isEmpty {
                    Text(note.snippet)
                        .font(.system(size: 11 * z))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.14) : (isHovered ? AppleNotesTheme.secondarySurface.opacity(0.75) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .aexusPointingHand()
        .onHover { hoveredNoteId = $0 ? note.id : (hoveredNoteId == note.id ? nil : hoveredNoteId) }
        .contextMenu {
            Button(note.isPinned ? L10n.t("取消置顶", "Unpin") : L10n.t("置顶", "Pin")) {
                appState.togglePin(noteId: note.id)
            }
            Divider()
            Button(L10n.t("删除笔记", "Delete Note"), role: .destructive) {
                appState.deleteNote(noteId: note.id)
            }
        }
    }
}
