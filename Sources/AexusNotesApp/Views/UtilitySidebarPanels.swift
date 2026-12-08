import SwiftUI
import AppKit
import AexusCore
import AexusGraph
import AexusWorkspace

public struct AttachmentsSidebarPanel: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
    }

    public var body: some View {
        let snap = sidebarStore.snapshot.attachments
        let activeKind = sidebarStore.selectedAttachmentKindFilter
        let recent = Array(snap.visibleAttachments.filter { activeKind == nil || $0.kind == activeKind }.prefix(6))
        let z = sidebarStore.uiZoomScale
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L10n.t("附件中心", "Attachments")).font(AppleNotesTheme.panelHeaderFont(scale: z)).tracking(0.6).foregroundStyle(AppleNotesTheme.secondaryText).lineLimit(1)
                Spacer(minLength: 4)
                if activeKind != nil {
                    Button { appState.selectedAttachmentKindFilter = nil } label: {
                        Text(L10n.t("显示全部", "Show All")).font(.system(size: 12 * z, weight: .semibold)).foregroundStyle(sidebarStore.accessibleAccentColor)
                    }.buttonStyle(.plain).aexusPointingHand()
                } else if snap.totalCount > 0 {
                    Text(UtilityPanelFormatters.byteSize(snap.totalBytes)).font(.system(size: 12 * z, weight: .medium)).foregroundStyle(AppleNotesTheme.secondaryText).monospacedDigit()
                }
            }.padding(.horizontal, 16).frame(height: 58)
            HairlineDivider(axis: .horizontal)

            ScrollView {
                VStack(alignment: .leading, spacing: 16 * min(1.3, z)) {
                    LazyVStack(spacing: 4) {
                        ForEach(Self.allCategories) { cat in
                            let count = snap.count(for: cat.kind)
                            AttachmentCategoryRow(
                                category: cat, count: count, sizeLabel: count > 0 ? UtilityPanelFormatters.byteSize(snap.bytes(for: cat.kind)) : nil,
                                isSelected: activeKind == cat.kind, accentColor: sidebarStore.accentColor, accentHex: sidebarStore.snapshot.accentHex, uiZoomScale: z
                            ) { appState.selectedAttachmentKindFilter = cat.kind; if sidebarStore.viewMode != .attachments { appState.viewMode = .attachments } }.equatable()
                        }
                    }
                    if !recent.isEmpty {
                        HairlineDivider(axis: .horizontal).padding(.horizontal, 4)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("最近使用", "Recent")).font(AppleNotesTheme.sidebarSectionFont(scale: z)).tracking(0.6).foregroundStyle(AppleNotesTheme.secondaryText).padding(.horizontal, 8).padding(.bottom, 2)
                            let lookup = appState.persistedReferenceNoteSummariesById
                            LazyVStack(spacing: 4) {
                                ForEach(recent) { att in
                                    let raw = lookup[att.noteId]?.title ?? L10n.t("未命名笔记", "Untitled Note")
                                    let title = raw.isEmpty ? L10n.t("未命名笔记", "Untitled Note") : LaTeXDisplayFormatter.formatForDisplay(raw)
                                    RecentAttachmentMiniRow(attachment: att, noteTitle: title, accentColor: sidebarStore.accentColor, accentHex: sidebarStore.snapshot.accentHex, uiZoomScale: z) {
                                        sidebarStore.attachmentBrowserQuery = ""; sidebarStore.attachmentBrowserSelection = att.id; appState.viewMode = .attachments
                                    }.equatable()
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 12).padding(.vertical, 14)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(AppleNotesTheme.sidebarBackground)
    }

    private static var allCategories: [AttachmentCategoryItem] {
        [
            .init(kind: nil, title: L10n.t("全部附件", "All Attachments"), icon: "square.grid.2x2", tintHex: AppleNotesTheme.defaultAccentHex),
            .init(kind: .image, title: L10n.t("图片与扫描件", "Photos & Scans"), icon: "photo.on.rectangle", tintHex: "#007AFF"),
            .init(kind: .sketch, title: L10n.t("手绘", "Sketches"), icon: "scribble.variable", tintHex: "#E5A900"),
            .init(kind: .pdf, title: "PDF", icon: "doc.richtext", tintHex: "#FF3B30"),
            .init(kind: .audio, title: L10n.t("录音", "Audio"), icon: "waveform", tintHex: "#AF52DE"),
            .init(kind: .file, title: L10n.t("其他文件", "Files"), icon: "doc.fill", tintHex: "#00C7BE")
        ]
    }
}

public struct TrashSidebarPanel: View {
    @ObservedObject private var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore

    public init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
    }

    public var body: some View {
        let deleted = appState.pageTreeEntries.filter(\.isDeleted)
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.t("最近删除", "Recently Deleted")).font(AppleNotesTheme.panelHeaderFont(scale: sidebarStore.uiZoomScale))
                .tracking(0.6).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 58)
            HairlineDivider(axis: .horizontal)
            VStack(spacing: 3) {
                filterRow(L10n.t("全部", "All"), icon: "trash", kind: nil, count: deleted.count)
                filterRow(L10n.t("笔记", "Notes"), icon: "note.text", kind: .notes, count: deleted.filter { $0.kind == .notes }.count)
                filterRow(L10n.t("块页面", "Block Pages"), icon: "doc", kind: .notion, count: deleted.filter { $0.kind == .notion }.count)
            }.padding(12)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(AppleNotesTheme.sidebarBackground)
    }

    private func filterRow(_ title: String, icon: String, kind: PageTreeKind?, count: Int) -> some View {
        let selected = sidebarStore.recentlyDeletedKind == kind
        return Button { sidebarStore.recentlyDeletedKind = kind } label: {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 18); Text(title); Spacer()
                Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
            }.font(.system(size: 13, weight: selected ? .semibold : .medium)).padding(.horizontal, 10).frame(height: 34)
            .background(selected ? AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor) : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 7, showHoverBackground: true)).aexusPointingHand()
        .accessibilityLabel(title).accessibilityValue(count.formatted()).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RecentlyDeletedWorkspaceView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var pageLibraryStore: PageLibraryStore
    @State private var pendingDelete: PageTreeEntry?
    @State private var isEmptyConfirmationPresented = false
    @State private var lastRestored: PageTreeEntry?

    init(appState: AppState) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._pageLibraryStore = ObservedObject(wrappedValue: appState.pageLibraryStore)
    }

    var body: some View {
        let kind = sidebarStore.recentlyDeletedKind
        let visible = appState.pageTreeEntries.filter { $0.isDeleted && (kind == nil || $0.kind == kind) }
        let folders = sidebarStore.snapshot.foldersById
        let isEmpty = visible.isEmpty
        let red = Color(nsColor: .systemRed)

        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.map { $0 == .notes ? L10n.t("已删除的笔记", "Deleted Notes") : L10n.t("已删除的块页面", "Deleted Block Pages") } ?? L10n.t("最近删除", "Recently Deleted")).font(.title3.weight(.semibold))
                    Text(L10n.t("\(visible.count) 项", "\(visible.count) \(visible.count == 1 ? "item" : "items")")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer()
                Button { isEmptyConfirmationPresented = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash").font(.system(size: 11.5, weight: .semibold))
                        Text(emptyCopy(kind).button).font(.system(size: 12.5, weight: .semibold))
                    }.foregroundStyle(isEmpty ? AppleNotesTheme.secondaryText : red).padding(.horizontal, 11).padding(.vertical, 5.5)
                    .background(isEmpty ? AppleNotesTheme.secondarySurface : red.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(isEmpty ? AppleNotesTheme.hairlineDivider : red.opacity(0.28), lineWidth: 0.75))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 14)).aexusPointingHand(!isEmpty).disabled(isEmpty).opacity(isEmpty ? 0.55 : 1)
            }.padding(.horizontal, 24).frame(height: 58)
            HairlineDivider(axis: .horizontal)

            if let restored = lastRestored {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(sidebarStore.accessibleAccentColor)
                    Text(L10n.t("已恢复“\(displayTitle(restored))”", "Restored \"\(displayTitle(restored))\"")).lineLimit(1)
                    Spacer()
                    Button(L10n.t("打开页面", "Open Page")) { appState.openPage(restored.reference) }.buttonStyle(.borderless)
                }.font(.subheadline).padding(.horizontal, 24).padding(.vertical, 9).background(AppleNotesTheme.sidebarSelectedFill(accent: sidebarStore.accentColor))
            }

            if isEmpty {
                ContentUnavailableView(L10n.t("没有已删除的页面", "No Recently Deleted Pages"), systemImage: "trash").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(PageTreeKind.allCases, id: \.self) { groupKind in
                            let entries = visible.filter { $0.kind == groupKind }
                            if !entries.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(groupKind == .notes ? L10n.t("笔记", "Notes") : L10n.t("块页面", "Block Pages")).font(.headline)
                                        if groupKind == .notes { Text(L10n.t("保留 30 天", "Kept for 30 days")).font(.caption).foregroundStyle(.secondary) }
                                    }.padding(.horizontal, 10).padding(.bottom, 4)
                                    ForEach(entries) { entry in
                                        let parent = (entry.originalParent ?? entry.parent).flatMap { appState.pageTreeEntry(for: $0) }
                                        pageRow(entry, originalLocation: parent.map(displayTitle) ?? folders[entry.folderId]?.name)
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: 740).padding(20).frame(maxWidth: .infinity)
                }.defaultScrollAnchor(.top)
            }
        }
        .background(AppleNotesTheme.notesListBackground)
        .alert(L10n.t("永久删除页面？", "Delete Page Permanently?"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { entry in
            Button(L10n.t("永久删除", "Delete Permanently"), role: .destructive) { appState.permanentlyDeletePage(entry.reference) }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { entry in Text(L10n.t("将永久删除“\(displayTitle(entry))”。", "\"\(displayTitle(entry))\" will be permanently deleted.")) }
        .alert(emptyCopy(kind).title, isPresented: $isEmptyConfirmationPresented) {
            Button(L10n.t("永久删除", "Delete Permanently"), role: .destructive) { performEmpty(kind) }
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
        } message: { Text(emptyCopy(kind).message) }
    }

    private func emptyCopy(_ kind: PageTreeKind?) -> (button: String, title: String, message: String) {
        switch kind {
        case .notes: return (L10n.t("清空笔记…", "Empty Notes…"), L10n.t("清空已删除的笔记？", "Empty Deleted Notes?"), L10n.t("将永久删除最近删除中的所有笔记，此操作无法撤销。", "All deleted Notes in Recently Deleted will be permanently removed."))
        case .notion: return (L10n.t("清空块页面…", "Empty Block Pages…"), L10n.t("清空已删除的块页面？", "Empty Deleted Block Pages?"), L10n.t("将永久删除最近删除中的所有块页面，此操作无法撤销。", "All deleted Block Pages in Recently Deleted will be permanently removed."))
        case nil: return (L10n.t("清倒废纸篓…", "Empty Trash…"), L10n.t("清空最近删除？", "Empty Recently Deleted?"), L10n.t("将永久删除最近删除中的所有笔记和块页面，此操作无法撤销。", "All deleted Notes and Block Pages in Recently Deleted will be permanently removed."))
        }
    }

    private func performEmpty(_ kind: PageTreeKind?) {
        switch kind {
        case .notes: appState.emptyRecentlyDeleted()
        case .notion: appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false); appState.blockWorkspaceStore.emptyPageTrash()
        case nil:
            if !appState.recentlyDeletedNoteSummaries.isEmpty { appState.emptyRecentlyDeleted() }
            appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: false)
            if !appState.blockWorkspaceStore.deletedPages.isEmpty { appState.blockWorkspaceStore.emptyPageTrash() }
        }
    }

    private func pageRow(_ entry: PageTreeEntry, originalLocation: String?) -> some View {
        let title = displayTitle(entry)
        return HStack(spacing: 12) {
            Image(systemName: entry.kind == .notes ? "note.text" : (entry.icon.isEmpty ? "doc" : entry.icon)).foregroundStyle(sidebarStore.accessibleAccentColor).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let loc = originalLocation, !loc.isEmpty { Text(loc).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Button {
                appState.restorePage(entry.reference)
                if appState.pageTreeEntries.contains(where: { $0.reference == entry.reference && !$0.isDeleted }) { lastRestored = entry }
            } label: { Label(L10n.t("恢复", "Restore"), systemImage: "arrow.uturn.backward").padding(.horizontal, 8).padding(.vertical, 5) }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 7, showHoverBackground: true)).aexusPointingHand()
            .help(L10n.t("恢复 \(title)", "Restore \(title)")).accessibilityLabel(L10n.t("恢复 \(title)", "Restore \(title)"))
            WorkspacePopoverDropdown(arrowEdge: .bottom, minMenuWidth: 168, maxMenuWidth: 210) { _ in
                Image(systemName: "ellipsis.circle").foregroundStyle(AppleNotesTheme.secondaryText)
                    .frame(width: 24, height: 24).contentShape(Circle())
            } content: { dismiss in
                WorkspaceDropdownRow(title: L10n.t("永久删除…", "Delete Permanently…"), systemImage: "trash", isDestructive: true) {
                    dismiss(); pendingDelete = entry
                }
            }
            .fixedSize().accessibilityLabel(L10n.t("页面操作：\(title)", "Page Actions: \(title)"))
        }.padding(.horizontal, 10).padding(.vertical, 6).background(AppleNotesTheme.secondarySurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

    private func displayTitle(_ entry: PageTreeEntry) -> String {
        entry.title.isEmpty ? L10n.t("未命名", "Untitled") : LaTeXDisplayFormatter.formatForDisplay(entry.title)
    }
}

private struct AttachmentCategoryItem: Identifiable, Equatable {
    let kind: AttachmentKind?; let title: String; let icon: String; let tintHex: String
    var id: String { kind?.rawValue ?? "all" }; var tint: Color { Color(hex: tintHex) }
}

private struct AttachmentCategoryRow: View, Equatable {
    let category: AttachmentCategoryItem; let count: Int; let sizeLabel: String?; let isSelected: Bool
    let accentColor: Color; let accentHex: String; let uiZoomScale: CGFloat; let onTap: () -> Void
    @State private var isHovered = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.category == rhs.category && lhs.count == rhs.count && lhs.sizeLabel == rhs.sizeLabel && lhs.isSelected == rhs.isSelected && lhs.accentHex == rhs.accentHex && lhs.uiZoomScale == rhs.uiZoomScale
    }
    var body: some View {
        let z = uiZoomScale
        Button(action: onTap) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(category.tint.opacity(isSelected ? 0.22 : 0.12)).frame(width: round(26 * z), height: round(26 * z))
                    Image(systemName: category.icon).font(.system(size: 13 * z, weight: .semibold)).foregroundStyle(category.tint)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(category.title).font(.system(size: 13 * z, weight: isSelected ? .semibold : .medium)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1)
                    if let sizeLabel { Text(sizeLabel).font(.system(size: 11 * z)).foregroundStyle(AppleNotesTheme.secondaryText).monospacedDigit().lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text("\(count)").font(.system(size: 11 * z, weight: .medium, design: .rounded)).foregroundStyle(isSelected ? AppleNotesTheme.primaryText : AppleNotesTheme.secondaryText)
                    .padding(.horizontal, 6.5).padding(.vertical, 2).background(Capsule().fill(isSelected ? accentColor.opacity(0.24) : AppleNotesTheme.secondarySurface)).monospacedDigit()
            }.padding(.horizontal, 8).padding(.vertical, 6 * min(1.25, z))
            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : (isHovered ? AppleNotesTheme.hoverSurface : .clear)))
            .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : .clear, lineWidth: 1)).contentShape(Rectangle())
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 7.5)).aexusPointingHand().onHover { h in withAnimation(AexusMotion.microHover) { isHovered = h } }
    }
}

private struct RecentAttachmentMiniRow: View, Equatable {
    let attachment: Attachment; let noteTitle: String; let accentColor: Color; let accentHex: String; let uiZoomScale: CGFloat; let onTap: () -> Void
    @State private var isHovered = false
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.attachment == rhs.attachment && lhs.noteTitle == rhs.noteTitle && lhs.accentHex == rhs.accentHex && lhs.uiZoomScale == rhs.uiZoomScale }
    private var iconName: String {
        switch attachment.kind { case .image: return "photo"; case .sketch: return "scribble.variable"; case .pdf: return "doc.richtext"; case .audio: return "waveform"; case .file: return "doc.fill" }
    }
    var body: some View {
        let z = uiZoomScale
        Button(action: onTap) {
            HStack(spacing: 9) {
                Image(systemName: iconName).font(.system(size: 13 * z, weight: .medium)).foregroundStyle(accentColor).frame(width: round(18 * z))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(attachment.filename).font(.system(size: 12.5 * z, weight: .medium)).foregroundStyle(AppleNotesTheme.primaryText).lineLimit(1).truncationMode(.middle)
                    Text("\(noteTitle) · \(UtilityPanelFormatters.byteSize(attachment.byteSize))").font(.system(size: 11 * z)).foregroundStyle(AppleNotesTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).padding(.vertical, 6 * min(1.25, z))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? AppleNotesTheme.hoverSurface : .clear)).contentShape(Rectangle())
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 8)).aexusPointingHand()
        .onHover { h in withAnimation(AexusMotion.microHover) { isHovered = h } }.help(L10n.t("选择附件", "Select Attachment")).accessibilityLabel(attachment.filename)
    }
}

private enum UtilityPanelFormatters {
    private static let byteFormatter: ByteCountFormatter = { let f = ByteCountFormatter(); f.countStyle = .file; return f }()
    static func byteSize(_ bytes: Int64) -> String { byteFormatter.string(fromByteCount: max(0, bytes)) }
}
