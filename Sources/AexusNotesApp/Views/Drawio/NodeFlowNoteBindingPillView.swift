import SwiftUI
import AexusCore
import AexusGraph

/// Lightweight floating contextual pill shown above the Node Flow canvas whenever ANY vertex shape is selected.
/// Makes universal shape-to-note binding, instant jumping, note switching, unbinding, and F2 text editing
/// effortlessly discoverable without cluttering the canvas.
public struct NodeFlowSelectionBindingPill: View {
    @ObservedObject public var appState: AppState
    @ObservedObject public var drawioStore: DrawioStudioStore
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    public let accentColor: Color
    public let isCompact: Bool

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isPickerPresented: Bool = false

    public init(
        appState: AppState,
        drawioStore: DrawioStudioStore,
        canvasController: DrawioCanvasController,
        accentColor: Color,
        isCompact: Bool = false
    ) {
        self.appState = appState
        self.drawioStore = drawioStore
        self.canvasController = canvasController
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.accentColor = accentColor
        self.isCompact = isCompact
    }

    private var boundDetachedNote: DrawioDetachedNote? {
        guard let noteId = canvasController.selectedNoteId else { return nil }
        return drawioStore.detachedNote(for: noteId)
    }

    private var boundNote: AexusCore.NoteSummary? {
        guard let noteId = canvasController.selectedNoteId,
              boundDetachedNote == nil,
              let note = appState.referenceNoteSummary(for: noteId),
              !note.isDeleted else { return nil }
        return note
    }

    private var boundFolderColor: Color {
        guard let note = boundNote,
              let hex = appState.foldersById[note.folderId]?.colorHex,
              !hex.isEmpty else {
            return accentColor
        }
        return Color(hex: hex)
    }

    private var trimmedShapeTitle: String {
        canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        let _ = l10n.language
        AexusFloatingGlassBar(
            cornerRadius: 12,
            horizontalPadding: 8,
            verticalPadding: 5
        ) {
            if let detached = boundDetachedNote {
                boundDetachedContent(note: detached)
            } else if let note = boundNote {
                boundContent(note: note)
            } else {
                unboundContent
            }
        }
        .onChange(of: canvasController.selectedCellId) { _, _ in
            if isPickerPresented {
                isPickerPresented = false
            }
        }
    }

    private var unboundContent: some View {
        HStack(spacing: 6) {
            if !isCompact && !trimmedShapeTitle.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "square.dashed")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AexusTokens.secondaryInk)
                    Text(trimmedShapeTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 130, alignment: .leading)
                }
                .padding(.leading, 3)

                pillDivider
            }

            Button {
                _ = drawioStore.createAndBindDecoupledPadNote(
                    cellId: canvasController.selectedCellId,
                    customTitle: trimmedShapeTitle.isEmpty ? nil : trimmedShapeTitle,
                    openFloatingWindow: true
                )
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.t("独立笔记", "Pad Note"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.purple)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(Color.purple.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.32), lineWidth: 0.75)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .aexusPointingHand()
            .help(L10n.t("创建与 Notes 完全解耦的 Pad 独立笔记并在小窗编辑", "Create a decoupled Pad note and edit in floating window"))

            Button {
                isPickerPresented.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(L10n.t("绑定笔记", "Bind Note"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(AexusTokens.selectedFill(accent: accentColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.75)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .aexusPointingHand()
            .help(L10n.t("将此形状绑定到已有笔记或新建笔记", "Bind this shape to an existing or new note"))
            .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                NodeFlowNotePickerView(
                    appState: appState,
                    drawioStore: drawioStore,
                    targetCellId: canvasController.selectedCellId,
                    shapeLabel: trimmedShapeTitle,
                    currentBoundNoteId: nil,
                    accentColor: accentColor,
                    isSheetStyle: false,
                    onDismiss: { isPickerPresented = false }
                )
            }

            pillDivider

            PillActionChip(
                systemImage: "pencil",
                title: isCompact ? nil : L10n.t("编辑文字 (F2)", "Edit Text (F2)"),
                tooltip: L10n.t("编辑形状文字 (F2 / Enter)", "Edit shape text (F2 / Enter)")
            ) {
                canvasController.editSelectedCellLabel(cellId: canvasController.selectedCellId)
            }
        }
    }

    private func boundDetachedContent(note: DrawioDetachedNote) -> some View {
        let noteTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("Pad 独立笔记", "Pad Note")
            : note.title

        return HStack(spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.purple)
                Text(noteTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isCompact ? 104 : 156, alignment: .leading)
            }
            .padding(.leading, 3)
            .help(L10n.t("Pad 独立笔记（与 Notes 解耦）：\(noteTitle)", "Decoupled Pad note: \(noteTitle)"))

            pillDivider

            Button {
                drawioStore.openFloatingNoteWindow(
                    noteId: note.id,
                    cellId: canvasController.selectedCellId,
                    shapeLabel: trimmedShapeTitle
                )
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.t("编辑笔记", "Edit Note"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.purple)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(Color.purple.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.32), lineWidth: 0.75)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .aexusPointingHand()
            .help(L10n.t("打开笔记小窗编辑（双击此形状也可直接打开）", "Open floating note window (or double-click this shape)"))

            PillActionChip(
                systemImage: "arrow.triangle.2.circlepath",
                title: isCompact ? nil : L10n.t("更换笔记", "Change Note"),
                tooltip: L10n.t("更换此形状绑定的笔记", "Change bound note")
            ) {
                isPickerPresented.toggle()
            }
            .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                NodeFlowNotePickerView(
                    appState: appState,
                    drawioStore: drawioStore,
                    targetCellId: canvasController.selectedCellId,
                    shapeLabel: trimmedShapeTitle,
                    currentBoundNoteId: note.id,
                    accentColor: accentColor,
                    isSheetStyle: false,
                    onDismiss: { isPickerPresented = false }
                )
            }

            PillActionChip(
                systemImage: "link.badge.minus",
                title: isCompact ? nil : L10n.t("解除绑定", "Unbind"),
                tooltip: L10n.t("解除笔记绑定", "Unbind note")
            ) {
                drawioStore.unbindCell(cellId: canvasController.selectedCellId)
            }

            pillDivider

            PillActionChip(
                systemImage: "pencil",
                title: isCompact ? "F2" : L10n.t("编辑文字 (F2)", "Edit Text (F2)"),
                tooltip: L10n.t("编辑此形状上的文字 (F2 / Enter)", "Edit shape text (F2 / Enter)")
            ) {
                canvasController.editSelectedCellLabel(cellId: canvasController.selectedCellId)
            }
        }
    }

    private func boundContent(note: AexusCore.NoteSummary) -> some View {
        let rawTitle = appState.liveNoteTitle(for: note.id) ?? note.title
        let formattedTitle = LaTeXDisplayFormatter.formatForDisplay(rawTitle)
        let noteTitle = formattedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.t("无标题笔记", "Untitled Note")
            : formattedTitle

        return HStack(spacing: 5) {
            // Bound Note Identity
            HStack(spacing: 5) {
                Image(systemName: note.isLocked ? "lock.doc.fill" : "doc.text.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(boundFolderColor)
                Text(noteTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: isCompact ? 104 : 156, alignment: .leading)
            }
            .padding(.leading, 3)
            .help(L10n.t("已绑定笔记：\(noteTitle)", "Bound note: \(noteTitle)"))

            pillDivider

            // Primary CTA: Open Floating Note Mini-Window (or Double-Click!)
            Button {
                drawioStore.openFloatingNoteWindow(
                    noteId: note.id,
                    cellId: canvasController.selectedCellId,
                    shapeLabel: trimmedShapeTitle
                )
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11, weight: .semibold))
                    Text(L10n.t("编辑笔记", "Edit Note"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(AexusTokens.selectedFill(accent: accentColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.75)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: false))
            .aexusPointingHand()
            .help(L10n.t("打开笔记小窗编辑（双击此形状也可直接打开）", "Open floating note window (or double-click this shape)"))

            // Change Note
            PillActionChip(
                systemImage: "arrow.triangle.2.circlepath",
                title: isCompact ? nil : L10n.t("更换笔记", "Change Note"),
                tooltip: L10n.t("更换此形状绑定的笔记", "Change bound note")
            ) {
                isPickerPresented.toggle()
            }
            .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                NodeFlowNotePickerView(
                    appState: appState,
                    drawioStore: drawioStore,
                    targetCellId: canvasController.selectedCellId,
                    shapeLabel: trimmedShapeTitle,
                    currentBoundNoteId: note.id,
                    accentColor: accentColor,
                    isSheetStyle: false,
                    onDismiss: { isPickerPresented = false }
                )
            }

            // Unbind
            PillActionChip(
                systemImage: "link.badge.minus",
                title: isCompact ? nil : L10n.t("解除绑定", "Unbind"),
                tooltip: L10n.t("解除笔记绑定（原笔记将被保留）", "Unbind note (keeps original note)")
            ) {
                drawioStore.unbindCell(cellId: canvasController.selectedCellId)
            }

            pillDivider

            // Edit Text (F2)
            PillActionChip(
                systemImage: "pencil",
                title: isCompact ? "F2" : L10n.t("编辑文字 (F2)", "Edit Text (F2)"),
                tooltip: L10n.t("编辑此形状上的文字 (F2 / Enter)", "Edit shape text (F2 / Enter)")
            ) {
                canvasController.editSelectedCellLabel(cellId: canvasController.selectedCellId)
            }
        }
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(AexusTokens.hairline)
            .frame(width: 1, height: 15)
            .padding(.horizontal, 1)
    }
}

private struct PillActionChip: View {
    let systemImage: String
    let title: String?
    let tooltip: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
            .padding(.horizontal, title == nil ? 6 : 7.5)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? AexusTokens.hoverFill : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: false))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - Fast Searchable Note Picker (Popover & Sheet) with Create & Bind New Note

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

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var searchText: String = ""
    @FocusState private var isSearchFocused: Bool

    public init(
        appState: AppState,
        drawioStore: DrawioStudioStore,
        targetCellId: String?,
        shapeLabel: String,
        currentBoundNoteId: UUID?,
        accentColor: Color,
        isSheetStyle: Bool = false,
        onDismiss: @escaping () -> Void
    ) {
        self.appState = appState
        self.drawioStore = drawioStore
        self._noteCatalogStore = ObservedObject(wrappedValue: appState.noteCatalogStore)
        self.targetCellId = targetCellId
        self.shapeLabel = shapeLabel
        self.currentBoundNoteId = currentBoundNoteId
        self.accentColor = accentColor
        self.isSheetStyle = isSheetStyle
        self.onDismiss = onDismiss
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var createNoteDefaultTitle: String {
        if !trimmedQuery.isEmpty {
            return trimmedQuery
        }
        let cleanShape = shapeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanShape.isEmpty {
            return cleanShape
        }
        return L10n.t("新节点笔记", "New Node Note")
    }

    private var filteredNotes: [ReadableNoteMetadata] {
        let q = trimmedQuery.lowercased()
        let all = appState.readableActiveNoteMetadata
        guard !q.isEmpty else { return all }
        return all.filter { note in
            let folderName = appState.foldersById[note.folderId]?.name.lowercased() ?? ""
            let formattedTitle = LaTeXDisplayFormatter.formatForDisplay(note.title).lowercased()
            let formattedSnippet = LaTeXDisplayFormatter.formatForDisplay(note.snippet).lowercased()
            return note.title.lowercased().contains(q)
                || formattedTitle.contains(q)
                || note.snippet.lowercased().contains(q)
                || formattedSnippet.contains(q)
                || folderName.contains(q)
                || note.tags.contains(where: { $0.lowercased().contains(q) })
        }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: currentBoundNoteId == nil ? "link.badge.plus" : "arrow.triangle.2.circlepath")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(
                    currentBoundNoteId == nil
                        ? L10n.t("绑定笔记", "Bind Note")
                        : L10n.t("更换绑定笔记", "Change Bound Note")
                )
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(AexusTokens.primaryInk)
                Spacer()
                if isSheetStyle {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                }
            }

            // Fast Search Field
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AexusTokens.secondaryInk)
                TextField(
                    L10n.t("搜索笔记标题、内容或标签…", "Search notes by title, content, or tag…"),
                    text: $searchText
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isSearchFocused)
                .onExitCommand {
                    if !searchText.isEmpty {
                        searchText = ""
                    } else {
                        onDismiss()
                    }
                }
                .onSubmit {
                    if let first = filteredNotes.first {
                        drawioStore.bindCellToExistingNote(cellId: targetCellId, noteId: first.id)
                        onDismiss()
                    } else if !trimmedQuery.isEmpty {
                        _ = drawioStore.createAndBindNewNoteForCell(cellId: targetCellId, customTitle: createNoteDefaultTitle)
                        onDismiss()
                    }
                }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AexusTokens.subtleControlFill)
            )

            // Top Quick Option: Create & Bind Decoupled Pad-Owned Note (Completely Separate from Notes)
            Button {
                _ = drawioStore.createAndBindDecoupledPadNote(
                    cellId: targetCellId,
                    customTitle: createNoteDefaultTitle,
                    openFloatingWindow: true
                )
                onDismiss()
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(Color.purple.opacity(0.14))
                            .frame(width: 26, height: 26)
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.purple)
                    }
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(L10n.t("新建独立 Pad 笔记（与 Notes 解耦）", "New Decoupled Pad Note"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.purple)
                            .lineLimit(1)
                        Text(L10n.t("由画板独立管理，不会出现在 Notes 页面", "Owned by Pad only, separate from Notes"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.purple.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .aexusPointingHand()

            // Secondary Quick Option: Create & Bind New Notes-Page Note
            Button {
                _ = drawioStore.createAndBindNewNoteForCell(
                    cellId: targetCellId,
                    customTitle: createNoteDefaultTitle
                )
                onDismiss()
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(accentColor.opacity(0.14))
                            .frame(width: 26, height: 26)
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accentColor)
                    }
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(
                            trimmedQuery.isEmpty
                                ? L10n.t("新建并绑定笔记", "Create & Bind New Note")
                                : L10n.t("新建并绑定「\(trimmedQuery)」", "Create & Bind \"\(trimmedQuery)\"")
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)

                        Text(
                            L10n.t(
                                "将创建标题为「\(createNoteDefaultTitle)」的新笔记并立即绑定",
                                "Creates \"\(createNoteDefaultTitle)\" and binds it to this shape"
                            )
                        )
                        .font(.system(size: 10.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(AexusTokens.selectedFill(accent: accentColor).opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: 8.5, showHoverBackground: false))
            .aexusPointingHand()

            Divider().opacity(0.5)

            // Filtered Notes List
            if filteredNotes.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                    Text(L10n.t("未找到匹配的已有笔记", "No matching notes found"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                    Text(L10n.t("点击上方即可直接新建并绑定", "Click above to create & bind a new note"))
                        .font(.system(size: 11))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 140)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filteredNotes) { note in
                            let formattedTitle = LaTeXDisplayFormatter.formatForDisplay(note.title)
                            let displayTitle = formattedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? L10n.t("无标题笔记", "Untitled Note")
                                : formattedTitle
                            let folder = appState.foldersById[note.folderId]
                            let isCurrentlyBound = (note.id == currentBoundNoteId)

                            Button {
                                drawioStore.bindCellToExistingNote(cellId: targetCellId, noteId: note.id)
                                onDismiss()
                            } label: {
                                HStack(spacing: 8.5) {
                                    Image(systemName: isCurrentlyBound ? "checkmark.circle.fill" : "doc.text")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(isCurrentlyBound ? accentColor : Color(hex: folder?.colorHex ?? "#64748B"))
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(displayTitle)
                                                .font(.system(size: 12.5, weight: isCurrentlyBound ? .semibold : .medium))
                                                .foregroundStyle(AexusTokens.primaryInk)
                                                .lineLimit(1)
                                            if let folderName = folder?.name, !folderName.isEmpty {
                                                Text(folderName)
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(AexusTokens.tertiaryInk)
                                                    .lineLimit(1)
                                            }
                                        }
                                        if !note.snippet.isEmpty {
                                            Text(LaTeXDisplayFormatter.formatForDisplay(note.snippet))
                                                .font(.system(size: 11))
                                                .foregroundStyle(AexusTokens.secondaryInk)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    if isCurrentlyBound {
                                        Text(L10n.t("当前", "Current"))
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(accentColor.opacity(0.12), in: Capsule())
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6.5)
                                .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .aexusInteractiveHover(cornerRadius: 7.5, isSelected: isCurrentlyBound, accentColor: accentColor)
                            .aexusPointingHand()
                        }
                    }
                }
                .frame(height: isSheetStyle ? 270 : 228)
            }

            if isSheetStyle {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Text(L10n.t("取消", "Cancel"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(AexusTokens.subtleControlFill))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: true))
                    .aexusPointingHand()
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(isSheetStyle ? 18 : 13)
        .frame(width: isSheetStyle ? 430 : 346)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }
}
