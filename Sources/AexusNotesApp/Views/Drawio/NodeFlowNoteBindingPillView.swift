import SwiftUI
import AexusCore
import AexusGraph

public struct NodeFlowSelectionBindingPill: View {
    @ObservedObject public var appState: AppState
    @ObservedObject public var drawioStore: DrawioStudioStore
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    public let accentColor: Color
    public let isCompact: Bool
    @State private var isPickerPresented = false

    public init(appState: AppState, drawioStore: DrawioStudioStore, canvasController: DrawioCanvasController, accentColor: Color, isCompact: Bool = false) {
        self.appState = appState; self.drawioStore = drawioStore; self.canvasController = canvasController
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.accentColor = accentColor; self.isCompact = isCompact
    }

    private var boundDetachedNote: DrawioDetachedNote? { canvasController.selectedNoteId.flatMap { drawioStore.detachedNote(for: $0) } }
    private var boundNote: AexusCore.NoteSummary? {
        guard let id = canvasController.selectedNoteId, boundDetachedNote == nil, let note = appState.referenceNoteSummary(for: id), !note.isDeleted else { return nil }
        return note
    }
    private var boundFolderColor: Color {
        guard let note = boundNote, let hex = appState.foldersById[note.folderId]?.colorHex, !hex.isEmpty else { return accentColor }
        return Color(hex: hex)
    }
    private var trimmedShapeTitle: String { canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        AexusFloatingGlassBar(cornerRadius: 12, horizontalPadding: 8, verticalPadding: 5) {
            if let d = boundDetachedNote {
                let title = d.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("Pad 独立笔记", "Pad Note") : d.title
                boundPill(noteId: d.id, icon: "doc.plaintext", iconColor: .purple, title: title,
                          help: L10n.t("Pad 独立笔记（与 Notes 解耦）：\(title)", "Decoupled Pad note: \(title)"),
                          ctaColor: .purple, ctaFill: Color.purple.opacity(0.12), ctaBorder: Color.purple.opacity(0.32),
                          unbindTip: L10n.t("解除笔记绑定", "Unbind note"))
            } else if let n = boundNote {
                let fmt = LaTeXDisplayFormatter.formatForDisplay(appState.liveNoteTitle(for: n.id) ?? n.title)
                let title = fmt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("无标题笔记", "Untitled Note") : fmt
                boundPill(noteId: n.id, icon: n.isLocked ? "lock.doc.fill" : "doc.text.fill", iconColor: boundFolderColor, title: title,
                          help: L10n.t("已绑定笔记：\(title)", "Bound note: \(title)"),
                          ctaColor: accentColor, ctaFill: AexusTokens.selectedFill(accent: accentColor), ctaBorder: AexusTokens.selectedBorder(accent: accentColor),
                          unbindTip: L10n.t("解除笔记绑定（原笔记将被保留）", "Unbind note (keeps original note)"))
            } else {
                unboundContent
            }
        }
        .onChange(of: canvasController.selectedCellId) { _, _ in if isPickerPresented { isPickerPresented = false } }
    }

    private var unboundContent: some View {
        HStack(spacing: 6) {
            if !isCompact && !trimmedShapeTitle.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "square.dashed").font(.system(size: 11, weight: .semibold)).foregroundStyle(AexusTokens.secondaryInk)
                    Text(trimmedShapeTitle).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1).truncationMode(.tail).frame(maxWidth: 130, alignment: .leading)
                }.padding(.leading, 3)
                pillDivider
            }
            tintedPillButton(icon: "doc.plaintext", iconSize: 11, title: L10n.t("独立笔记", "Pad Note"), spacing: 4.5, hPad: 9, color: .purple, fill: Color.purple.opacity(0.12), border: Color.purple.opacity(0.32),
                             tip: L10n.t("创建与 Notes 完全解耦的 Pad 独立笔记并在小窗编辑", "Create a decoupled Pad note and edit in floating window")) {
                _ = drawioStore.createAndBindDecoupledPadNote(cellId: canvasController.selectedCellId, customTitle: trimmedShapeTitle.isEmpty ? nil : trimmedShapeTitle, openFloatingWindow: true)
            }
            tintedPillButton(icon: "link.badge.plus", iconSize: 11.5, title: L10n.t("绑定笔记", "Bind Note"), spacing: 5, hPad: 9, color: accentColor, fill: AexusTokens.selectedFill(accent: accentColor), border: AexusTokens.selectedBorder(accent: accentColor),
                             tip: L10n.t("将此形状绑定到已有笔记或新建笔记", "Bind this shape to an existing or new note")) { isPickerPresented.toggle() }
                .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) { pickerPopover(boundNoteId: nil) }
            pillDivider
            PillActionChip(systemImage: "pencil", title: isCompact ? nil : L10n.t("编辑文字 (F2)", "Edit Text (F2)"), tooltip: L10n.t("编辑形状文字 (F2 / Enter)", "Edit shape text (F2 / Enter)")) {
                canvasController.editSelectedCellLabel(cellId: canvasController.selectedCellId)
            }
        }
    }

    private func boundPill(noteId: UUID, icon: String, iconColor: Color, title: String, help: String, ctaColor: Color, ctaFill: Color, ctaBorder: Color, unbindTip: String) -> some View {
        HStack(spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(iconColor)
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1).truncationMode(.tail).frame(maxWidth: isCompact ? 104 : 156, alignment: .leading)
            }.padding(.leading, 3).help(help)
            pillDivider
            tintedPillButton(icon: "macwindow", iconSize: 11, title: L10n.t("编辑笔记", "Edit Note"), spacing: 4.5, hPad: 8.5, color: ctaColor, fill: ctaFill, border: ctaBorder,
                             tip: L10n.t("打开笔记小窗编辑（双击此形状也可直接打开）", "Open floating note window (or double-click this shape)")) {
                drawioStore.openFloatingNoteWindow(noteId: noteId, cellId: canvasController.selectedCellId, shapeLabel: trimmedShapeTitle)
            }
            PillActionChip(systemImage: "arrow.triangle.2.circlepath", title: isCompact ? nil : L10n.t("更换笔记", "Change Note"), tooltip: L10n.t("更换此形状绑定的笔记", "Change bound note")) { isPickerPresented.toggle() }
                .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) { pickerPopover(boundNoteId: noteId) }
            PillActionChip(systemImage: "link.badge.minus", title: isCompact ? nil : L10n.t("解除绑定", "Unbind"), tooltip: unbindTip) { drawioStore.unbindCell(cellId: canvasController.selectedCellId) }
            pillDivider
            PillActionChip(systemImage: "pencil", title: isCompact ? "F2" : L10n.t("编辑文字 (F2)", "Edit Text (F2)"), tooltip: L10n.t("编辑此形状上的文字 (F2 / Enter)", "Edit shape text (F2 / Enter)")) {
                canvasController.editSelectedCellLabel(cellId: canvasController.selectedCellId)
            }
        }
    }

    private func tintedPillButton(icon: String, iconSize: CGFloat, title: String, spacing: CGFloat, hPad: CGFloat, color: Color, fill: Color, border: Color, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: spacing) { Image(systemName: icon).font(.system(size: iconSize, weight: .semibold)); Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1) }
                .foregroundStyle(color).padding(.horizontal, hPad).padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(border, lineWidth: 0.75))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false)).aexusPointingHand().help(tip)
    }

    private func pickerPopover(boundNoteId: UUID?) -> NodeFlowNotePickerView {
        NodeFlowNotePickerView(appState: appState, drawioStore: drawioStore, targetCellId: canvasController.selectedCellId, shapeLabel: trimmedShapeTitle, currentBoundNoteId: boundNoteId, accentColor: accentColor, isSheetStyle: false, onDismiss: { isPickerPresented = false })
    }

    private var pillDivider: some View { Rectangle().fill(AexusTokens.hairline).frame(width: 1, height: 15).padding(.horizontal, 1) }
}

private struct PillActionChip: View {
    let systemImage: String; let title: String?; let tooltip: String; let action: () -> Void
    @State private var isHovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 11, weight: .medium))
                if let title, !title.isEmpty { Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1) }
            }
            .foregroundStyle(isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
            .padding(.horizontal, title == nil ? 6 : 7.5).padding(.vertical, 4.5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHovered ? AexusTokens.hoverFill : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: false))
        .onHover { isHovered = $0 }.aexusPointingHand().help(tooltip).accessibilityLabel(tooltip)
    }
}

public struct NodeFlowNotePickerView: View {
    @ObservedObject public var appState: AppState
    @ObservedObject public var drawioStore: DrawioStudioStore
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    public let targetCellId: String?
    public let shapeLabel: String
    public let currentBoundNoteId: UUID?
    public let accentColor: Color
    public let isSheetStyle: Bool
    public let onDismiss: () -> Void
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    public init(appState: AppState, drawioStore: DrawioStudioStore, targetCellId: String?, shapeLabel: String, currentBoundNoteId: UUID?, accentColor: Color, isSheetStyle: Bool = false, onDismiss: @escaping () -> Void) {
        self.appState = appState; self.drawioStore = drawioStore; self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.targetCellId = targetCellId; self.shapeLabel = shapeLabel; self.currentBoundNoteId = currentBoundNoteId
        self.accentColor = accentColor; self.isSheetStyle = isSheetStyle; self.onDismiss = onDismiss
    }

    private var trimmedQuery: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var createNoteDefaultTitle: String {
        if !trimmedQuery.isEmpty { return trimmedQuery }
        let s = shapeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? L10n.t("新节点笔记", "New Node Note") : s
    }
    private var filteredNotes: [ReadableNoteMetadata] {
        let q = trimmedQuery.lowercased(); let all = appState.readableActiveNoteMetadata
        guard !q.isEmpty else { return all }
        return all.filter { n in
            n.title.lowercased().contains(q) || LaTeXDisplayFormatter.formatForDisplay(n.title).lowercased().contains(q)
                || n.snippet.lowercased().contains(q) || LaTeXDisplayFormatter.formatForDisplay(n.snippet).lowercased().contains(q)
                || (appState.foldersById[n.folderId]?.name.lowercased().contains(q) ?? false) || n.tags.contains { $0.lowercased().contains(q) }
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: currentBoundNoteId == nil ? "link.badge.plus" : "arrow.triangle.2.circlepath").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(accentColor)
                Text(currentBoundNoteId == nil ? L10n.t("绑定笔记", "Bind Note") : L10n.t("更换绑定笔记", "Change Bound Note")).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                Spacer()
                if isSheetStyle { Button(action: onDismiss) { Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(AexusTokens.tertiaryInk) }.buttonStyle(.plain).aexusPointingHand() }
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                TextField(L10n.t("搜索笔记标题、内容或标签…", "Search notes by title, content, or tag…"), text: $searchText)
                    .textFieldStyle(.plain).font(.system(size: 12.5)).focused($isSearchFocused)
                    .onExitCommand { if !searchText.isEmpty { searchText = "" } else { onDismiss() } }
                    .onSubmit {
                        if let first = filteredNotes.first { drawioStore.bindCellToExistingNote(cellId: targetCellId, noteId: first.id); onDismiss() }
                        else if !trimmedQuery.isEmpty { _ = drawioStore.createAndBindNewNoteForCell(cellId: targetCellId, customTitle: createNoteDefaultTitle); onDismiss() }
                    }
                if !searchText.isEmpty { Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(AexusTokens.tertiaryInk) }.buttonStyle(.plain).aexusPointingHand() }
            }.padding(.horizontal, 9).padding(.vertical, 6.5).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.subtleControlFill))

            quickCreateRow(icon: "doc.plaintext", color: .purple, title: L10n.t("新建独立 Pad 笔记（与 Notes 解耦）", "New Decoupled Pad Note"),
                           subtitle: L10n.t("由画板独立管理，不会出现在 Notes 页面", "Owned by Pad only, separate from Notes"), fill: Color.purple.opacity(0.07), border: nil, cornerRadius: 8) {
                _ = drawioStore.createAndBindDecoupledPadNote(cellId: targetCellId, customTitle: createNoteDefaultTitle, openFloatingWindow: true); onDismiss()
            }
            quickCreateRow(icon: "plus", color: accentColor,
                           title: trimmedQuery.isEmpty ? L10n.t("新建并绑定笔记", "Create & Bind New Note") : L10n.t("新建并绑定「\(trimmedQuery)」", "Create & Bind \"\(trimmedQuery)\""),
                           subtitle: L10n.t("将创建标题为「\(createNoteDefaultTitle)」的新笔记并立即绑定", "Creates \"\(createNoteDefaultTitle)\" and binds it to this shape"),
                           fill: AexusTokens.selectedFill(accent: accentColor).opacity(0.65), border: AexusTokens.selectedBorder(accent: accentColor), cornerRadius: 8.5) {
                _ = drawioStore.createAndBindNewNoteForCell(cellId: targetCellId, customTitle: createNoteDefaultTitle); onDismiss()
            }

            Divider().opacity(0.5)
            if filteredNotes.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "doc.text.magnifyingglass").font(.system(size: 18, weight: .light)).foregroundStyle(AexusTokens.tertiaryInk)
                    Text(L10n.t("未找到匹配的已有笔记", "No matching notes found")).font(.system(size: 12, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                    Text(L10n.t("点击上方即可直接新建并绑定", "Click above to create & bind a new note")).font(.system(size: 11)).foregroundStyle(AexusTokens.tertiaryInk)
                }.frame(maxWidth: .infinity).frame(height: 140)
            } else {
                ScrollView { LazyVStack(alignment: .leading, spacing: 3) { ForEach(filteredNotes) { notePickerRow($0) } } }.frame(height: isSheetStyle ? 270 : 228)
            }
            if isSheetStyle {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Text(L10n.t("取消", "Cancel")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                            .padding(.horizontal, 14).padding(.vertical, 6).background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(AexusTokens.subtleControlFill))
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: true)).aexusPointingHand().keyboardShortcut(.cancelAction)
                }
            }
        }.padding(isSheetStyle ? 18 : 13).frame(width: isSheetStyle ? 430 : 346).onAppear { DispatchQueue.main.async { isSearchFocused = true } }
    }

    private func quickCreateRow(icon: String, color: Color, title: String, subtitle: String, fill: Color, border: Color?, cornerRadius: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(color.opacity(0.14)).frame(width: 26, height: 26)
                    Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(color).lineLimit(1)
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1)
                }
                Spacer()
            }.padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(border ?? .clear, lineWidth: border == nil ? 0 : 0.75))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: cornerRadius, showHoverBackground: false)).aexusPointingHand()
    }

    private func notePickerRow(_ note: ReadableNoteMetadata) -> some View {
        let fmt = LaTeXDisplayFormatter.formatForDisplay(note.title)
        let title = fmt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("无标题笔记", "Untitled Note") : fmt
        let folder = appState.foldersById[note.folderId]; let isBound = note.id == currentBoundNoteId
        return Button { drawioStore.bindCellToExistingNote(cellId: targetCellId, noteId: note.id); onDismiss() } label: {
            HStack(spacing: 8.5) {
                Image(systemName: isBound ? "checkmark.circle.fill" : "doc.text").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isBound ? accentColor : Color(hex: folder?.colorHex ?? "#64748B")).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 12.5, weight: isBound ? .semibold : .medium)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                        if let name = folder?.name, !name.isEmpty { Text(name).font(.system(size: 10)).foregroundStyle(AexusTokens.tertiaryInk).lineLimit(1) }
                    }
                    if !note.snippet.isEmpty { Text(LaTeXDisplayFormatter.formatForDisplay(note.snippet)).font(.system(size: 11)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if isBound {
                    Text(L10n.t("当前", "Current")).font(.system(size: 10, weight: .semibold)).foregroundStyle(accentColor)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(accentColor.opacity(0.12), in: Capsule())
                }
            }.padding(.horizontal, 8).padding(.vertical, 6.5).contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }.buttonStyle(.plain).aexusInteractiveHover(cornerRadius: 7.5, isSelected: isBound, accentColor: accentColor).aexusPointingHand()
    }
}
