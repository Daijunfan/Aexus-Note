import SwiftUI
import AexusCore
import AexusGraph

/// Floating Apple Keynote / Freeform-grade Style, Alignment & Node-Note Inspector Popover.
/// Replaces the cluttered 1990s Draw.io right-hand format sidebar with curated 1-click semantic palettes,
/// crisp stroke/corner/connector controls, multi-node alignment, hierarchical auto-layout, and 1:1 Note binding actions.
public struct DrawioStyleInspectorPopover: View {
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let accentColor: Color
    public let onDismiss: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        canvasController: DrawioCanvasController,
        drawioStore: DrawioStudioStore,
        accentColor: Color = Color(hex: "#F08705"),
        onDismiss: @escaping () -> Void
    ) {
        self.canvasController = canvasController
        self.drawioStore = drawioStore
        self.accentColor = accentColor
        self.onDismiss = onDismiss
    }

    private let swatchColumns = [
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7),
        GridItem(.flexible(), spacing: 7)
    ]

    @ViewBuilder
    public var body: some View {
        if let appState = drawioStore.appState {
            DrawioInspectorCatalogContent(noteCatalogStore: appState.noteCatalogStore) {
                inspectorContent
            }
        } else {
            inspectorContent
        }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        let _ = l10n.language
        let hasSelection = canvasController.selectionCount > 0
        let style = canvasController.selectedStyle

        VStack(alignment: .leading, spacing: 14) {
            // Header Summary
            HStack(spacing: 6) {
                Image(systemName: hasSelection ? "slider.horizontal.3" : "paintbrush.pointed")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(selectionSummaryTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if !hasSelection {
                    Text(L10n.t("请先选中图形以应用样式", "Select a shape to style"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            // 1. Curated 8 Semantic Color Swatches (Fill + Stroke + Ink Paired)
            VStack(alignment: .leading, spacing: 7) {
                sectionCaption(L10n.t("精选语义配色", "Semantic Palettes"))
                LazyVGrid(columns: swatchColumns, spacing: 7) {
                    ForEach(DrawioSemanticStylePreset.curated) { preset in
                        let isMatched = hasSelection
                            && style.strokeHex.caseInsensitiveCompare(preset.strokeHex) == .orderedSame
                        SemanticSwatchPill(
                            preset: preset,
                            isSelected: isMatched,
                            isEnabled: hasSelection
                        ) {
                            canvasController.applySemanticStylePreset(preset)
                        }
                    }
                }
            }
            .opacity(hasSelection ? 1.0 : 0.55)

            Divider().opacity(0.45)

            // 2. Stroke Width, Dash, Corner & Connector Routing
            VStack(alignment: .leading, spacing: 9) {
                sectionCaption(L10n.t("线条与形态", "Stroke & Shape"))

                HStack(spacing: 6) {
                    // Stroke Widths: 1pt / 2pt / 3pt
                    HStack(spacing: 2) {
                        strokeWeightChip(label: L10n.t("细", "Thin"), width: 1.2, current: style.strokeWidth, enabled: hasSelection)
                        strokeWeightChip(label: L10n.t("标准", "Med"), width: 1.8, current: style.strokeWidth, enabled: hasSelection)
                        strokeWeightChip(label: L10n.t("粗", "Bold"), width: 2.8, current: style.strokeWidth, enabled: hasSelection)
                    }
                    .padding(2)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AexusTokens.subtleControlFill)
                    )

                    Spacer(minLength: 2)

                    // Solid vs Dashed
                    InspectorToggleChip(
                        title: style.isDashed ? L10n.t("虚线", "Dashed") : L10n.t("实线", "Solid"),
                        icon: style.isDashed ? "line.diagonal" : "minus",
                        isActive: style.isDashed,
                        isEnabled: hasSelection,
                        accentColor: accentColor
                    ) {
                        canvasController.updateSelectedStyle(isDashed: !style.isDashed)
                    }

                    // Rounded vs Sharp
                    InspectorToggleChip(
                        title: L10n.t("圆角", "Rounded"),
                        icon: "squareshape",
                        isActive: style.isRounded,
                        isEnabled: hasSelection,
                        accentColor: accentColor
                    ) {
                        canvasController.updateSelectedStyle(isRounded: !style.isRounded)
                    }
                }

                // Connector Routing (Orthogonal / Curved / Straight)
                HStack(spacing: 4) {
                    routingButton(.orthogonal, title: L10n.t("正交折线", "Orthogonal"), icon: "arrow.turn.down.right", current: style.edgeRouting, enabled: hasSelection)
                    routingButton(.curved, title: L10n.t("平滑曲线", "Curved"), icon: "point.topleft.down.curvedto.point.bottomright.up", current: style.edgeRouting, enabled: hasSelection)
                    routingButton(.straight, title: L10n.t("直线", "Straight"), icon: "line.diagonal.arrow", current: style.edgeRouting, enabled: hasSelection)
                }
                .padding(2.5)
                .background(
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(AexusTokens.subtleControlFill)
                )
            }
            .opacity(hasSelection ? 1.0 : 0.55)

            Divider().opacity(0.45)

            // 3. Multi-Node Alignment & 1-Click Auto-Layout
            VStack(alignment: .leading, spacing: 8) {
                sectionCaption(L10n.t("对齐分布与自动排版", "Align & Auto-Layout"))

                HStack(spacing: 4) {
                    alignIconButton(.left, icon: "align.horizontal.left", tip: L10n.t("左对齐", "Align Left"))
                    alignIconButton(.center, icon: "align.horizontal.center", tip: L10n.t("水平居中", "Align Center"))
                    alignIconButton(.right, icon: "align.horizontal.right", tip: L10n.t("右对齐", "Align Right"))
                    alignIconButton(.top, icon: "align.vertical.top", tip: L10n.t("顶对齐", "Align Top"))
                    alignIconButton(.middle, icon: "align.vertical.center", tip: L10n.t("垂直居中", "Align Middle"))
                    alignIconButton(.bottom, icon: "align.vertical.bottom", tip: L10n.t("底对齐", "Align Bottom"))
                    Spacer(minLength: 2)
                    alignIconButton(.distributeH, icon: "distribute.horizontal", tip: L10n.t("水平等距分布", "Distribute Horizontally"))
                    alignIconButton(.distributeV, icon: "distribute.vertical", tip: L10n.t("垂直等距分布", "Distribute Vertically"))
                }
                .opacity(canvasController.selectionCount >= 2 ? 1.0 : 0.45)

                HStack(spacing: 8) {
                    Button {
                        canvasController.runAutoLayout(direction: .leftToRight)
                        onDismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.right.square")
                                .font(.system(size: 12, weight: .semibold))
                            Text(L10n.t("横向自动排版 (LR)", "Auto-Layout (LR)"))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(AexusTokens.primaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AexusTokens.subtleControlFill)
                        )
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: true))
                    .aexusPointingHand()

                    Button {
                        canvasController.runAutoLayout(direction: .topToBottom)
                        onDismiss()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.square")
                                .font(.system(size: 12, weight: .semibold))
                            Text(L10n.t("纵向自动排版 (TB)", "Auto-Layout (TB)"))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(AexusTokens.primaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(AexusTokens.subtleControlFill)
                        )
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8, showHoverBackground: true))
                    .aexusPointingHand()
                }
            }

            // 4. Contextual 1:1 Node <-> Note Binding Section
            if canvasController.selectionCount > 0 && canvasController.isSelectedVertex {
                Divider().opacity(0.45)
                nodeNoteFusionSection
            }
        }
        .padding(14)
        .frame(width: 364)
    }

    private var selectionSummaryTitle: String {
        let count = canvasController.selectionCount
        if count == 0 {
            return L10n.t("画布排版与样式", "Canvas Style & Layout")
        }
        if count == 1 {
            if canvasController.isSelectedEdge {
                return L10n.t("已选中连线", "Selected Connector")
            }
            let raw = canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? L10n.t("已选中形状", "Selected Shape") : raw
        }
        return L10n.t("已选中 \(count) 个元素", "\(count) Selected")
    }

    @ViewBuilder
    private var nodeNoteFusionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionCaption(L10n.t("形状关联笔记", "Bound Note"))

            if let noteId = canvasController.selectedNoteId,
               let boundNote = drawioStore.appState?.referenceNoteSummary(for: noteId),
               !boundNote.isDeleted {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(accentColor)
                    let formattedBoundTitle = LaTeXDisplayFormatter.formatForDisplay(boundNote.title)
                    Text(formattedBoundTitle.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : formattedBoundTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        drawioStore.jumpToBoundNoteFromActiveCanvas(
                            noteId: noteId,
                            cellId: canvasController.selectedCellId,
                            shapeLabel: canvasController.selectedCellTitle
                        )
                        onDismiss()
                    } label: {
                        Text(L10n.t("打开笔记", "Open"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true))
                    .aexusPointingHand()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AexusTokens.selectedFill(accent: accentColor))
                )

                HStack(spacing: 6) {
                    fusionActionSmallButton(title: L10n.t("投射公式/摘要", "Project Spec"), icon: "function") {
                        drawioStore.projectNoteSpecToCanvasCell(noteId: noteId, cellId: canvasController.selectedCellId)
                        onDismiss()
                    }
                    if let cellId = canvasController.selectedCellId {
                        fusionActionSmallButton(title: L10n.t("展开大纲子节点", "Expand Outline"), icon: "arrow.triangle.branch") {
                            drawioStore.expandNoteOutlineDownstreamOnCanvas(noteId: noteId, cellId: cellId)
                            onDismiss()
                        }
                    }
                }
            } else {
                HStack(spacing: 7) {
                    fusionActionSmallButton(title: L10n.t("新建关联笔记", "New Note"), icon: "plus.square.on.square") {
                        _ = drawioStore.createAndBindNewNoteForCell(cellId: canvasController.selectedCellId)
                        onDismiss()
                    }
                    fusionActionSmallButton(title: L10n.t("绑定已有笔记…", "Bind Note…"), icon: "link") {
                        drawioStore.pendingCellIdForBinding = canvasController.selectedCellId
                        drawioStore.pendingCellTitleForBinding = canvasController.selectedCellTitle
                        drawioStore.isNotePickerPresented = true
                        onDismiss()
                    }
                }
            }
        }
    }

    private func sectionCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AexusTokens.secondaryInk)
    }

    private func strokeWeightChip(label: String, width: Double, current: Double, enabled: Bool) -> some View {
        let isSelected = enabled && abs(current - width) < 0.45
        return Button {
            guard enabled else { return }
            withAnimation(AexusMotion.snappySpring) {
                canvasController.updateSelectedStyle(strokeWidth: width)
            }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? accentColor : AexusTokens.primaryInk)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8.5)
                .padding(.vertical, 4.5)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(isSelected ? AexusTokens.elevatedCard : Color.clear)
                )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6.5, showHoverBackground: enabled && !isSelected))
        .disabled(!enabled)
        .aexusPointingHand(enabled)
    }

    private func routingButton(
        _ kind: DrawioEdgeRoutingKind,
        title: String,
        icon: String,
        current: DrawioEdgeRoutingKind,
        enabled: Bool
    ) -> some View {
        let isSelected = enabled && current == kind
        return Button {
            guard enabled else { return }
            withAnimation(AexusMotion.snappySpring) {
                canvasController.updateSelectedStyle(edgeRouting: kind)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isSelected ? accentColor : AexusTokens.primaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(isSelected ? AexusTokens.elevatedCard : Color.clear)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5, showHoverBackground: enabled && !isSelected))
        .disabled(!enabled)
        .aexusPointingHand(enabled)
    }

    private func alignIconButton(_ action: DrawioAlignAction, icon: String, tip: String) -> some View {
        let enabled = canvasController.selectionCount >= 2
        return Button {
            guard enabled else { return }
            canvasController.alignOrDistribute(action)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AexusTokens.primaryInk)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(AexusTokens.subtleControlFill)
                )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6.5, showHoverBackground: enabled))
        .disabled(!enabled)
        .aexusPointingHand(enabled)
        .help(tip)
    }

    private func fusionActionSmallButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(AexusTokens.primaryInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(AexusTokens.subtleControlFill)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7.5, showHoverBackground: true))
        .aexusPointingHand()
    }
}

private struct SemanticSwatchPill: View {
    let preset: DrawioSemanticStylePreset
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let fill = Color(hex: preset.fillHex)
        let stroke = Color(hex: preset.strokeHex)

        Button(action: action) {
            VStack(spacing: 4) {
                Circle()
                    .fill(fill)
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .strokeBorder(stroke, lineWidth: 2.2)
                    )

                Text(preset.localizedName)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isSelected
                            ? stroke.opacity(0.14)
                            : (isHovered && isEnabled ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.45))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(isSelected ? stroke.opacity(0.65) : AexusTokens.hairline, lineWidth: isSelected ? 1.1 : 0.7)
            )
            .animation(AexusMotion.microHover, value: isHovered)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 8.5, showHoverBackground: false))
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .aexusPointingHand(isEnabled)
    }
}

private struct InspectorToggleChip: View {
    let title: String
    let icon: String
    let isActive: Bool
    let isEnabled: Bool
    let accentColor: Color
    let action: () -> Void

    var body: some View {
        Button {
            guard isEnabled else { return }
            withAnimation(AexusMotion.snappySpring) {
                action()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? AexusTokens.selectedFill(accent: accentColor) : AexusTokens.subtleControlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isActive ? AexusTokens.selectedBorder(accent: accentColor) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: isEnabled && !isActive))
        .disabled(!isEnabled)
        .aexusPointingHand(isEnabled)
    }
}

/// Observe the existing catalog without introducing a fallback store or changing the public initializer.
@MainActor
private struct DrawioInspectorCatalogContent<Content: View>: View {
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    private let content: () -> Content

    init(noteCatalogStore: NoteCatalogStore, @ViewBuilder content: @escaping () -> Content) {
        self._noteCatalogStore = ObservedObject(wrappedValue: noteCatalogStore)
        self.content = content
    }

    var body: some View { content() }
}
