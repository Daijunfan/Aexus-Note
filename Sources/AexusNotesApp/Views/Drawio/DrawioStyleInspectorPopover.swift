import SwiftUI
import AexusCore
import AexusGraph

public struct DrawioStyleInspectorPopover: View {
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let accentColor: Color
    public let onDismiss: () -> Void

    public init(canvasController: DrawioCanvasController, drawioStore: DrawioStudioStore, accentColor: Color = Color(hex: "#F08705"), onDismiss: @escaping () -> Void) {
        self.canvasController = canvasController; self.drawioStore = drawioStore; self.accentColor = accentColor; self.onDismiss = onDismiss
    }

    private let swatchColumns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

    @ViewBuilder
    public var body: some View {
        if let appState = drawioStore.appState {
            DrawioInspectorCatalogContent(noteCatalogStore: appState.noteCatalogStore) { inspectorContent }
        } else { inspectorContent }
    }

    @ViewBuilder
    private var inspectorContent: some View {
        let hasSelection = canvasController.selectionCount > 0
        let style = canvasController.selectedStyle
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: hasSelection ? "slider.horizontal.3" : "paintbrush.pointed").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(accentColor)
                Text(selectionSummaryTitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                Spacer(minLength: 4)
                if !hasSelection {
                    Text(L10n.t("请先选中图形以应用样式", "Select a shape to style")).font(.system(size: 10.5)).foregroundStyle(AexusTokens.tertiaryInk).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                sectionCaption(L10n.t("精选语义配色", "Semantic Palettes"))
                LazyVGrid(columns: swatchColumns, spacing: 7) {
                    ForEach(DrawioSemanticStylePreset.curated) { preset in
                        let isMatched = hasSelection && style.strokeHex.caseInsensitiveCompare(preset.strokeHex) == .orderedSame
                        SemanticSwatchPill(preset: preset, isSelected: isMatched, isEnabled: hasSelection) { canvasController.applySemanticStylePreset(preset) }
                    }
                }
            }.opacity(hasSelection ? 1 : 0.55)

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 9) {
                sectionCaption(L10n.t("线条与形态", "Stroke & Shape"))
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        strokeWeightChip(L10n.t("细", "Thin"), width: 1.2, current: style.strokeWidth, enabled: hasSelection)
                        strokeWeightChip(L10n.t("标准", "Med"), width: 1.8, current: style.strokeWidth, enabled: hasSelection)
                        strokeWeightChip(L10n.t("粗", "Bold"), width: 2.8, current: style.strokeWidth, enabled: hasSelection)
                    }.padding(2).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.subtleControlFill))
                    Spacer(minLength: 2)
                    InspectorToggleChip(title: style.isDashed ? L10n.t("虚线", "Dashed") : L10n.t("实线", "Solid"), icon: style.isDashed ? "line.diagonal" : "minus", isActive: style.isDashed, isEnabled: hasSelection, accentColor: accentColor) { canvasController.updateSelectedStyle(isDashed: !style.isDashed) }
                    InspectorToggleChip(title: L10n.t("圆角", "Rounded"), icon: "squareshape", isActive: style.isRounded, isEnabled: hasSelection, accentColor: accentColor) { canvasController.updateSelectedStyle(isRounded: !style.isRounded) }
                }
                HStack(spacing: 4) {
                    routingButton(.orthogonal, title: L10n.t("正交折线", "Orthogonal"), icon: "arrow.turn.down.right", current: style.edgeRouting, enabled: canvasController.isSelectedEdge)
                    routingButton(.curved, title: L10n.t("平滑曲线", "Curved"), icon: "point.topleft.down.curvedto.point.bottomright.up", current: style.edgeRouting, enabled: canvasController.isSelectedEdge)
                    routingButton(.straight, title: L10n.t("直线", "Straight"), icon: "line.diagonal.arrow", current: style.edgeRouting, enabled: canvasController.isSelectedEdge)
                }.padding(2.5).background(RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(AexusTokens.subtleControlFill)).opacity(canvasController.isSelectedEdge ? 1 : 0.45)
            }.opacity(hasSelection ? 1 : 0.55)

            Divider().opacity(0.45)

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
                }.opacity(canvasController.selectionCount >= 2 ? 1 : 0.45)

                HStack(spacing: 8) {
                    actionPill(icon: "arrow.right.square", iconSize: 12, title: L10n.t("横向自动排版 (LR)", "Auto-Layout (LR)"), fontSize: 11.5, vPad: 6.5, hPad: 0, radius: 8, fixedH: true) {
                        canvasController.runAutoLayout(direction: .leftToRight); onDismiss()
                    }
                    actionPill(icon: "arrow.down.square", iconSize: 12, title: L10n.t("纵向自动排版 (TB)", "Auto-Layout (TB)"), fontSize: 11.5, vPad: 6.5, hPad: 0, radius: 8, fixedH: true) {
                        canvasController.runAutoLayout(direction: .topToBottom); onDismiss()
                    }
                }
            }

            if hasSelection && canvasController.isSelectedVertex { Divider().opacity(0.45); nodeNoteFusionSection }
        }.padding(14).frame(width: 364)
    }

    private var selectionSummaryTitle: String {
        let c = canvasController.selectionCount
        if c == 0 { return L10n.t("画布排版与样式", "Canvas Style & Layout") }
        if c == 1 {
            if canvasController.isSelectedEdge { return L10n.t("已选中连线", "Selected Connector") }
            let raw = canvasController.selectedCellTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? L10n.t("已选中形状", "Selected Shape") : raw
        }
        return L10n.t("已选中 \(c) 个元素", "\(c) Selected")
    }

    @ViewBuilder
    private var nodeNoteFusionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionCaption(L10n.t("形状关联笔记", "Bound Note"))
            if let noteId = canvasController.selectedNoteId, let detached = drawioStore.detachedNote(for: noteId) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext").font(.system(size: 12)).foregroundStyle(Color.purple)
                    let title = LaTeXDisplayFormatter.formatForDisplay(detached.title)
                    Text(title.isEmpty ? L10n.t("Pad 独立笔记", "Pad Note") : title).font(.system(size: 12, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                    Spacer()
                    Button {
                        drawioStore.openFloatingNoteWindow(noteId: noteId, cellId: canvasController.selectedCellId, shapeLabel: canvasController.selectedCellTitle); onDismiss()
                    } label: {
                        Text(L10n.t("打开笔记", "Open")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.purple)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 7).padding(.vertical, 3)
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true)).aexusPointingHand()
                }.padding(.horizontal, 9).padding(.vertical, 6.5).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.selectedFill(accent: Color.purple)))
            } else if let noteId = canvasController.selectedNoteId, let bound = drawioStore.appState?.referenceNoteSummary(for: noteId), !bound.isDeleted {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill").font(.system(size: 12)).foregroundStyle(accentColor)
                    let title = LaTeXDisplayFormatter.formatForDisplay(bound.title)
                    Text(title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : title).font(.system(size: 12, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                    Spacer()
                    Button {
                        drawioStore.jumpToBoundNoteFromActiveCanvas(noteId: noteId, cellId: canvasController.selectedCellId, shapeLabel: canvasController.selectedCellTitle); onDismiss()
                    } label: {
                        Text(L10n.t("打开笔记", "Open")).font(.system(size: 11, weight: .semibold)).foregroundStyle(accentColor)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 7).padding(.vertical, 3)
                    }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6, showHoverBackground: true)).aexusPointingHand()
                }.padding(.horizontal, 9).padding(.vertical, 6.5).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.selectedFill(accent: accentColor)))

                HStack(spacing: 6) {
                    actionPill(icon: "function", iconSize: 11, title: L10n.t("投射公式/摘要", "Project Spec"), fontSize: 11, vPad: 6, hPad: 6, radius: 7.5, fixedH: false) {
                        drawioStore.projectNoteSpecToCanvasCell(noteId: noteId, cellId: canvasController.selectedCellId); onDismiss()
                    }
                    if let cellId = canvasController.selectedCellId {
                        actionPill(icon: "arrow.triangle.branch", iconSize: 11, title: L10n.t("展开大纲子节点", "Expand Outline"), fontSize: 11, vPad: 6, hPad: 6, radius: 7.5, fixedH: false) {
                            drawioStore.expandNoteOutlineDownstreamOnCanvas(noteId: noteId, cellId: cellId); onDismiss()
                        }
                    }
                }
            } else {
                HStack(spacing: 7) {
                    actionPill(icon: "plus.square.on.square", iconSize: 11, title: L10n.t("新建关联笔记", "New Note"), fontSize: 11, vPad: 6, hPad: 6, radius: 7.5, fixedH: false) {
                        _ = drawioStore.createAndBindNewNoteForCell(cellId: canvasController.selectedCellId); onDismiss()
                    }
                    actionPill(icon: "link", iconSize: 11, title: L10n.t("绑定已有笔记…", "Bind Note…"), fontSize: 11, vPad: 6, hPad: 6, radius: 7.5, fixedH: false) {
                        drawioStore.pendingCellIdForBinding = canvasController.selectedCellId
                        drawioStore.pendingCellTitleForBinding = canvasController.selectedCellTitle
                        drawioStore.isNotePickerPresented = true; onDismiss()
                    }
                }
            }
        }
    }

    private func sectionCaption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(AexusTokens.secondaryInk)
    }

    private func strokeWeightChip(_ label: String, width: Double, current: Double, enabled: Bool) -> some View {
        let sel = enabled && abs(current - width) < 0.45
        return Button { guard enabled else { return }; withAnimation(AexusMotion.snappySpring) { canvasController.updateSelectedStyle(strokeWidth: width) } } label: {
            Text(label).font(.system(size: 11, weight: sel ? .semibold : .medium)).foregroundStyle(sel ? accentColor : AexusTokens.primaryInk)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 8.5).padding(.vertical, 4.5)
                .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(sel ? AexusTokens.elevatedCard : .clear))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 6.5, showHoverBackground: enabled && !sel)).disabled(!enabled).aexusPointingHand(enabled)
    }

    private func routingButton(_ kind: DrawioEdgeRoutingKind, title: String, icon: String, current: DrawioEdgeRoutingKind, enabled: Bool) -> some View {
        let sel = enabled && current == kind
        return Button { guard enabled else { return }; withAnimation(AexusMotion.snappySpring) { canvasController.updateSelectedStyle(edgeRouting: kind) } } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11, weight: sel ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }.foregroundStyle(sel ? accentColor : AexusTokens.primaryInk).frame(maxWidth: .infinity).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(sel ? AexusTokens.elevatedCard : .clear))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6.5, showHoverBackground: enabled && !sel)).disabled(!enabled).aexusPointingHand(enabled)
    }

    private func alignIconButton(_ action: DrawioAlignAction, icon: String, tip: String) -> some View {
        let enabled = canvasController.selectionCount >= 2
        return Button { guard enabled else { return }; canvasController.alignOrDistribute(action) } label: {
            Image(systemName: icon).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AexusTokens.primaryInk)
                .frame(width: 28, height: 26).background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(AexusTokens.subtleControlFill))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6.5, showHoverBackground: enabled)).disabled(!enabled).aexusPointingHand(enabled).help(tip)
    }

    private func actionPill(icon: String, iconSize: CGFloat, title: String, fontSize: CGFloat, vPad: CGFloat, hPad: CGFloat, radius: CGFloat, fixedH: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon).font(.system(size: iconSize, weight: .semibold))
                Text(title).font(.system(size: fontSize, weight: .medium)).lineLimit(1).fixedSize(horizontal: fixedH, vertical: false)
            }.foregroundStyle(AexusTokens.primaryInk).frame(maxWidth: .infinity).padding(.vertical, vPad).padding(.horizontal, hPad)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(AexusTokens.subtleControlFill))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: radius, showHoverBackground: true)).aexusPointingHand()
    }
}

private struct SemanticSwatchPill: View {
    let preset: DrawioSemanticStylePreset; let isSelected: Bool; let isEnabled: Bool; let action: () -> Void
    @State private var isHovered = false
    var body: some View {
        let stroke = Color(hex: preset.strokeHex)
        Button(action: action) {
            VStack(spacing: 4) {
                Circle().fill(Color(hex: preset.fillHex)).frame(width: 22, height: 22).overlay(Circle().strokeBorder(stroke, lineWidth: 2.2))
                Text(preset.localizedName).font(.system(size: 10.5, weight: isSelected ? .semibold : .medium)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(isSelected ? stroke.opacity(0.14) : (isHovered && isEnabled ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.45))))
            .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).strokeBorder(isSelected ? stroke.opacity(0.65) : AexusTokens.hairline, lineWidth: isSelected ? 1.1 : 0.7))
            .animation(AexusMotion.microHover, value: isHovered)
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 8.5, showHoverBackground: false)).disabled(!isEnabled).onHover { isHovered = $0 }.aexusPointingHand(isEnabled)
    }
}

private struct InspectorToggleChip: View {
    let title: String; let icon: String; let isActive: Bool; let isEnabled: Bool; let accentColor: Color; let action: () -> Void
    var body: some View {
        Button { guard isEnabled else { return }; withAnimation(AexusMotion.snappySpring) { action() } } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: isActive ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }.foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk).padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isActive ? AexusTokens.selectedFill(accent: accentColor) : AexusTokens.subtleControlFill))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isActive ? AexusTokens.selectedBorder(accent: accentColor) : .clear, lineWidth: 0.75))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 7, showHoverBackground: isEnabled && !isActive)).disabled(!isEnabled).aexusPointingHand(isEnabled)
    }
}

@MainActor
private struct DrawioInspectorCatalogContent<Content: View>: View {
    @ObservedObject private var noteCatalogStore: NoteCatalogStore
    private let content: () -> Content
    init(noteCatalogStore: NoteCatalogStore, @ViewBuilder content: @escaping () -> Content) { self._noteCatalogStore = ObservedObject(wrappedValue: noteCatalogStore); self.content = content }
    var body: some View { content() }
}
