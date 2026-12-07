import SwiftUI
import AexusCore

public struct TagsAndSmartSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared
    @FocusState private var isFilteringTags: Bool
    @State private var query = ""
    @State private var renameToken: TagsPanelRenameToken?
    @State private var renameDraft = ""
    @State private var deletingTag: String?

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
    }

    private var activeFolder: SmartFolderRowModel? {
        guard case .smartFolder(let id) = sidebarStore.selectedDestination else { return nil }
        return sidebarStore.snapshot.smartFolderRows.first { $0.id == id }
    }

    private var hasFilters: Bool { activeFolder != nil || !sidebarStore.selectedTags.isEmpty }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            HStack {
                Text(L10n.t("标签与智能文件夹", "Tags & Smart Folders"))
                    .font(AppleNotesTheme.panelHeaderFont(scale: sidebarStore.uiZoomScale))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    appState.openNewSmartFolderSheet()
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: true))
                .aexusPointingHand()
                .help(L10n.t("新建智能文件夹", "New Smart Folder"))
                .accessibilityLabel(L10n.t("新建智能文件夹", "New Smart Folder"))
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            HairlineDivider(axis: .horizontal)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    sectionTitle(L10n.t("智能文件夹", "Smart Folders"))
                    if sidebarStore.snapshot.smartFolderRows.isEmpty {
                        Button {
                            appState.openNewSmartFolderSheet()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(L10n.t("新建智能文件夹…", "New Smart Folder…"))
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(sidebarStore.accessibleAccentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 7, showHoverBackground: true))
                        .aexusPointingHand()
                    }
                    ForEach(sidebarStore.snapshot.smartFolderRows) { row in
                        smartFolderRow(row)
                    }

                    sectionTitle(L10n.t("标签", "Tags"))
                        .padding(.top, 12)

                    if sidebarStore.snapshot.tagCounts.isEmpty {
                        emptyHint(L10n.t("在笔记中添加 #标签，即可在这里筛选。", "Add #tags in your notes to filter them here."))
                    } else {
                        tagFilterField
                        let matches = matchingTags
                        if matches.isEmpty {
                            emptyHint(L10n.t("没有匹配的标签。", "No matching tags."))
                        }
                        ForEach(matches) { item in
                            tagRow(item)
                        }
                    }
                }
                .padding(12)
            }

            if hasFilters {
                HairlineDivider(axis: .horizontal)
                matchingNotes
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppleNotesTheme.sidebarBackground)
        .sheet(item: $renameToken) { token in
            TagsPanelRenameSheet(
                oldTag: token.tag, draft: $renameDraft, accentColor: sidebarStore.accentColor,
                onSave: {
                    appState.renameTag(from: token.tag, to: $0)
                    renameToken = nil
                },
                onCancel: { renameToken = nil }
            )
        }
        .alert(L10n.t("删除标签？", "Delete Tag?"), isPresented: Binding(
            get: { deletingTag != nil },
            set: { if !$0 { deletingTag = nil } }
        ), presenting: deletingTag) { tag in
            Button(L10n.t("删除标签", "Delete Tag"), role: .destructive) { appState.deleteTag(tag) }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { tag in
            Text(L10n.t("将从所有使用 #\(tag) 的未锁定笔记中移除该标签。", "This will remove #\(tag) from all unlocked notes using this tag."))
        }
    }

    private var matchingTags: [TagCountItem] {
        let needle = query.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
        return sidebarStore.snapshot.tagCounts.filter { needle.isEmpty || $0.tag.localizedCaseInsensitiveContains(needle) }
    }

    private var tagFilterField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(L10n.t("查找标签", "Find tags"), text: $query)
                .textFieldStyle(.plain)
                .focused($isFilteringTags)
                .onSubmit {
                    if let first = matchingTags.first {
                        appState.toggleTagFilter(first.tag)
                        selectVisibleNote()
                    }
                }
                .onKeyPress(.escape) {
                    guard !query.isEmpty else { return .ignored }
                    query = ""
                    return .handled
                }
            if !query.isEmpty {
                Button {
                    query = ""
                    isFilteringTags = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.t("清除标签搜索", "Clear tag search"))
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 7))
        .padding(.bottom, 4)
    }

    private func smartFolderRow(_ row: SmartFolderRowModel) -> some View {
        let selected = activeFolder?.id == row.id
        return HStack(spacing: 2) {
            rowButton(row.smartFolder.name, icon: row.smartFolder.icon, count: row.matchCount, selected: selected) {
                if sidebarStore.isSearchActive { appState.clearSearch() }
                appState.selectedDestination = selected ? .allNotes : .smartFolder(row.id)
                selectVisibleNote()
            }
            Menu {
                Button(L10n.t("编辑条件…", "Edit Rules…"), systemImage: "pencil") { appState.openEditSmartFolderSheet(row.smartFolder) }
                Button(L10n.t("删除智能文件夹", "Delete Smart Folder"), systemImage: "trash", role: .destructive) { appState.deleteSmartFolder(id: row.id) }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 19)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(AppleNotesTheme.secondaryText)
            .fixedSize()
            .aexusPointingHand()
            .help(L10n.t("智能文件夹操作：\(row.smartFolder.name)", "Smart folder actions: \(row.smartFolder.name)"))
            .accessibilityLabel(L10n.t("智能文件夹操作：\(row.smartFolder.name)", "Smart folder actions: \(row.smartFolder.name)"))
        }
    }

    private func tagRow(_ item: TagCountItem) -> some View {
        HStack(spacing: 2) {
            rowButton(item.tag, icon: "number", count: item.count, selected: sidebarStore.selectedTags.contains(item.tag)) {
                appState.toggleTagFilter(item.tag)
                selectVisibleNote()
            }
            Menu {
                Button(L10n.t("重命名标签…", "Rename Tag…"), systemImage: "pencil") {
                    renameDraft = item.tag
                    renameToken = TagsPanelRenameToken(tag: item.tag)
                }
                Button(L10n.t("创建智能文件夹", "Create Smart Folder"), systemImage: "folder.badge.gearshape") {
                    appState.createSmartFolderFromTag(item.tag)
                }
                Button(L10n.t("删除标签…", "Delete Tag…"), systemImage: "trash", role: .destructive) { deletingTag = item.tag }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 19)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(AppleNotesTheme.secondaryText)
            .fixedSize()
            .aexusPointingHand()
            .help(L10n.t("标签操作：#\(item.tag)", "Tag actions: #\(item.tag)"))
            .accessibilityLabel(L10n.t("标签操作：#\(item.tag)", "Tag actions: #\(item.tag)"))
        }
    }

    private var matchingNotes: some View {
        let notes = sidebarStore.snapshot.displayedNotes
        let tags = sidebarStore.selectedTags.sorted().map { "#\($0)" }
        let filterTitle = ([activeFolder?.smartFolder.name].compactMap { $0 } + tags).joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("\(notes.count) 条匹配笔记", "\(notes.count) Matching \(notes.count == 1 ? "Note" : "Notes")"))
                        .font(.system(size: 12, weight: .semibold))
                    Text(filterTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(filterTitle)
                }
                Spacer(minLength: 4)
                Button(L10n.t("清除", "Clear")) {
                    appState.clearTagFilters(includingSmartFolder: activeFolder != nil)
                    query = ""
                    selectVisibleNote()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(sidebarStore.accessibleAccentColor)
                .accessibilityLabel(L10n.t("清除筛选", "Clear filters"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            if notes.isEmpty {
                emptyHint(L10n.t("没有符合条件的笔记。", "No notes match the current filters."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(notes) { note in
                            rowButton(
                                note.title.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : note.title, icon: "note.text", count: nil,
                                selected: sidebarStore.selectedNoteId == note.id
                            ) { appState.navigateToNote(id: note.id) }
                        }
                    }
                }
                .frame(minHeight: 68, maxHeight: 204)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func rowButton(_ title: String, icon: String, count: Int?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(selected ? sidebarStore.accessibleAccentColor : .secondary)
                    .frame(width: 16)
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 3)
                if let count {
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 13 * sidebarStore.uiZoomScale, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 8)
            .frame(minHeight: 29)
            .background(selected ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 7, showHoverBackground: true))
        .aexusPointingHand()
        .accessibilityLabel(title)
        .accessibilityValue(count?.formatted() ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.bottom, 3)
    }

    private func emptyHint(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
    }

    private func selectVisibleNote() {
        let matches = sidebarStore.snapshot.displayedNotes
        if let selected = sidebarStore.selectedNoteId, matches.contains(where: { $0.id == selected }) { return }
        let next = matches.first?.id
        appState.selectedNoteId = next
        appState.selectedNoteIds = next.map { [$0] } ?? []
    }
}

private struct TagsPanelRenameToken: Identifiable {
    var id: String { tag }
    let tag: String
}

private struct TagsPanelRenameSheet: View {
    let oldTag: String
    @Binding var draft: String
    let accentColor: Color
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @ObservedObject private var l10n = AexusLocalization.shared

    private var cleanedDraft: String {
        draft.trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespacesAndNewlines))
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("重命名标签 #\(oldTag)", "Rename Tag #\(oldTag)"))
                .font(.headline)

            Text(L10n.t("未锁定笔记和使用此标签的智能文件夹条件将自动更新。", "Unlocked notes and smart folder rules using this tag will be updated automatically."))
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField(L10n.t("新标签名称", "New tag name"), text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitIfValid()
                }

            HStack {
                Button(action: onCancel) {
                    Text(L10n.t("取消", "Cancel"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .aexusPointingHand()
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    submitIfValid()
                } label: {
                    Text(L10n.t("重命名", "Rename"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(cleanedDraft.isEmpty ? Color.secondary : Color.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5.5)
                        .background(
                            cleanedDraft.isEmpty ? AexusTokens.subtleControlFill : accentColor,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7))
                .aexusPointingHand(!cleanedDraft.isEmpty)
                .disabled(cleanedDraft.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 330)
    }

    private func submitIfValid() {
        let cleaned = cleanedDraft
        guard !cleaned.isEmpty else { return }
        onSave(cleaned)
    }
}
