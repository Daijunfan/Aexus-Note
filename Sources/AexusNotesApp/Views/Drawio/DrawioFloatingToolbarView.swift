import SwiftUI
import AexusCore
import AexusGraph
import AexusWorkspace

public struct DrawioFloatingToolbarView: View {
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let accentColor: Color
    public let isDarkAppearance: Bool
    public let isCompact: Bool
    public let availableWidth: CGFloat?

    @Namespace private var toolModeNamespace
    @State private var isStencilPopoverPresented = false
    @State private var isStylePopoverPresented = false

    public init(canvasController: DrawioCanvasController, drawioStore: DrawioStudioStore, accentColor: Color = Color(hex: "#F08705"), isDarkAppearance: Bool = false, isCompact: Bool = false, availableWidth: CGFloat? = nil) {
        self.canvasController = canvasController; self.drawioStore = drawioStore; self.accentColor = accentColor
        self.isDarkAppearance = isDarkAppearance; self.isCompact = isCompact; self.availableWidth = availableWidth
    }

    private struct QuickShapeButtonSpec: Identifiable {
        let id: String; let kind: DrawioQuickShapeKind; let icon: String; var glyphText: String? = nil; let tooltip: String
    }

    private var primaryShapes: [QuickShapeButtonSpec] {
        [
            .init(id: "roundedCard", kind: .roundedCard, icon: "rectangle", tooltip: L10n.t("插入圆角模块卡片", "Insert Rounded Card")),
            .init(id: "pill", kind: .pill, icon: "capsule", tooltip: L10n.t("插入胶囊起止节点", "Insert Pill / Stage")),
            .init(id: "diamond", kind: .diamond, icon: "diamond", tooltip: L10n.t("插入条件判断菱形", "Insert Decision Diamond")),
            .init(id: "circle", kind: .circle, icon: "circle", tooltip: L10n.t("插入圆形状态节点", "Insert Circle / State")),
            .init(id: "database", kind: .database, icon: "cylinder.split.1x2", tooltip: L10n.t("插入数据库存储节点", "Insert Database")),
            .init(id: "text", kind: .text, icon: "text.alignleft", glyphText: "Aa", tooltip: L10n.t("插入纯文本批注", "Insert Text Label")),
            .init(id: "container", kind: .container, icon: "macwindow", tooltip: L10n.t("插入分组泳道框", "Insert Group / Swimlane"))
        ]
    }

    private enum DockTier { case fullWithLabels, fullIconsOnly, compactShapes, narrow, ultraNarrow }

    private var resolvedDockTier: DockTier {
        let rawWidth = availableWidth ?? (isCompact ? 680 : 1080)
        let w = max(0, rawWidth - 240)
        if w >= 960 && !isCompact { return .fullWithLabels }
        if w >= 820 { return .fullIconsOnly }
        if w >= 700 { return .compactShapes }
        return w >= 460 ? .narrow : .ultraNarrow
    }

    public var body: some View {
        let shapes = primaryShapes; let tier = resolvedDockTier
        AexusFloatingGlassBar(cornerRadius: 15, horizontalPadding: 8, verticalPadding: 5) {
            HStack(spacing: tier == .ultraNarrow ? 2.5 : 4) {
                toolModeSwitcher
                switch tier {
                case .fullWithLabels, .fullIconsOnly:
                    dockDivider; HStack(spacing: 2.5) { shapeButtons(shapes); smartEdgeButton }; dockDivider
                    inspectorAndTemplatePills(showsLabel: tier == .fullWithLabels)
                case .compactShapes:
                    dockDivider; HStack(spacing: 2.5) { shapeButtons(Array(shapes.prefix(4))); moreShapesMenu(shapes: Array(shapes.dropFirst(4))); smartEdgeButton }; dockDivider
                    inspectorAndTemplatePills(showsLabel: false)
                case .narrow:
                    dockDivider; moreShapesMenu(shapes: shapes, includeSmartEdge: true); dockDivider
                    inspectorAndTemplatePills(showsLabel: false)
                case .ultraNarrow:
                    moreShapesMenu(shapes: shapes, includeSmartEdge: true); compactOverflowToolsMenu
                }
            }.fixedSize(horizontal: true, vertical: true)
        }
    }

    private func shapeButtons(_ items: [QuickShapeButtonSpec]) -> some View {
        ForEach(items) { item in
            DockIconButton(systemImage: item.icon, glyphText: item.glyphText, isActive: false, showBadgeDot: false, accentColor: accentColor, tooltip: item.tooltip) {
                canvasController.insertQuickShape(item.kind)
            }
        }
    }

    private var toolModeSwitcher: some View {
        HStack(spacing: 2) {
            toolModeButton(mode: .select, icon: "cursorarrow", tooltip: L10n.t("选择与移动工具 (V)", "Select & Move Tool (V)"))
            toolModeButton(mode: .pan, icon: "hand.raised", tooltip: L10n.t("抓手平移画布 (H / 按住空格 Space)", "Hand Pan Tool (H / Hold Space)"))
        }.padding(2).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AexusTokens.subtleControlFill.opacity(0.65)))
    }

    private var smartEdgeButton: some View {
        DockIconButton(
            systemImage: "point.topleft.down.curvedto.point.bottomright.up",
            isActive: canvasController.activeToolMode == .connect, showBadgeDot: false, accentColor: accentColor,
            tooltip: canvasController.selectionCount >= 2 ? L10n.t("一键正交连线选中的多个节点", "Connect Selected Shapes") : L10n.t("智能连线模式 (C — 依次点击两个形状即可连线)", "Smart Connect Mode (C — Click Two Shapes)")
        ) { canvasController.insertQuickShape(.smartEdge) }
    }

    private func moreShapesMenu(shapes: [QuickShapeButtonSpec], includeSmartEdge: Bool = false) -> some View {
        WorkspacePopoverDropdown(arrowEdge: .top, minMenuWidth: 210, maxMenuWidth: 260, maxMenuHeight: 360) { isOpen in
            Image(systemName: "plus.square.on.square").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isOpen ? accentColor : AexusTokens.secondaryInk)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOpen ? AexusTokens.selectedFill(accent: accentColor) : Color.clear))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } content: { dismiss in
            ForEach(shapes) { item in
                WorkspaceDropdownRow(title: item.tooltip, systemImage: item.icon, accentColor: accentColor) {
                    dismiss(); canvasController.insertQuickShape(item.kind)
                }
            }
            if includeSmartEdge {
                WorkspaceDropdownDivider()
                WorkspaceDropdownRow(
                    title: L10n.t("智能正交连线", "Smart Connector"),
                    systemImage: "point.topleft.down.curvedto.point.bottomright.up",
                    isSelected: canvasController.activeToolMode == .connect,
                    accentColor: accentColor
                ) { dismiss(); canvasController.insertQuickShape(.smartEdge) }
            }
        }
        .fixedSize().help(L10n.t("插入形状", "Insert Shape"))
    }

    private var compactOverflowToolsMenu: some View {
        WorkspacePopoverDropdown(arrowEdge: .top, minMenuWidth: 180, maxMenuWidth: 220) { isOpen in
            Image(systemName: "ellipsis.circle").font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isOpen ? accentColor : AexusTokens.secondaryInk)
                .frame(width: 28, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isOpen ? AexusTokens.selectedFill(accent: accentColor) : Color.clear))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } content: { dismiss in
            WorkspaceDropdownRow(
                title: L10n.t("图形库", "Shapes"), systemImage: "square.on.circle",
                isSelected: isStencilPopoverPresented || canvasController.isAdvancedShapeDrawerVisible, accentColor: accentColor
            ) { dismiss(); DispatchQueue.main.async { isStencilPopoverPresented = true } }
            WorkspaceDropdownRow(
                title: L10n.t("样式排版", "Style"), systemImage: "paintbrush.pointed",
                isSelected: isStylePopoverPresented, accentColor: accentColor
            ) { dismiss(); DispatchQueue.main.async { isStylePopoverPresented = true } }
            WorkspaceDropdownRow(
                title: L10n.t("模板", "Templates"), systemImage: "sparkles.rectangle.stack",
                isSelected: drawioStore.isTemplateGalleryPresented, accentColor: accentColor
            ) { dismiss(); drawioStore.isTemplateGalleryPresented = true }
        }
        .fixedSize()
        .help(L10n.t("图形库、样式与模板", "Shapes, Style & Templates"))
        .popover(isPresented: $isStencilPopoverPresented, arrowEdge: .top) { stencilPopover }
        .popover(isPresented: $isStylePopoverPresented, arrowEdge: .top) { stylePopover }
    }

    private func inspectorAndTemplatePills(showsLabel: Bool) -> some View {
        HStack(spacing: 3) {
            DockLabelPillButton(systemImage: "square.on.circle", title: L10n.t("图形库", "Shapes"), showsLabel: showsLabel,
                                isActive: isStencilPopoverPresented || canvasController.isAdvancedShapeDrawerVisible, showDot: canvasController.isAdvancedShapeDrawerVisible,
                                accentColor: accentColor, tooltip: L10n.t("打开精选图形面板与完整专业元件抽屉", "Open curated shapes & full stencil drawer")) { isStencilPopoverPresented.toggle() }
                .popover(isPresented: $isStencilPopoverPresented, arrowEdge: .top) { stencilPopover }
            DockLabelPillButton(systemImage: "paintbrush.pointed", title: L10n.t("样式排版", "Style"), showsLabel: showsLabel,
                                isActive: isStylePopoverPresented, showDot: isStylePopoverPresented, accentColor: accentColor,
                                tooltip: L10n.t("语义配色、线宽圆角、对齐分布与自动排版", "Colors, stroke, alignment & auto-layout")) { isStylePopoverPresented.toggle() }
                .popover(isPresented: $isStylePopoverPresented, arrowEdge: .top) { stylePopover }
            DockLabelPillButton(systemImage: "sparkles.rectangle.stack", title: L10n.t("模板", "Templates"), showsLabel: showsLabel,
                                isActive: drawioStore.isTemplateGalleryPresented, showDot: false, accentColor: accentColor,
                                tooltip: L10n.t("从内置节点流图模板新建", "Create from built-in Node Flow templates")) { drawioStore.isTemplateGalleryPresented = true }
        }
    }

    private var stencilPopover: some View { DrawioStencilPopoverView(canvasController: canvasController, accentColor: accentColor) { isStencilPopoverPresented = false } }
    private var stylePopover: some View { DrawioStyleInspectorPopover(canvasController: canvasController, drawioStore: drawioStore, accentColor: accentColor) { isStylePopoverPresented = false } }
    private var dockDivider: some View { Rectangle().fill(AexusTokens.hairline).frame(width: 1, height: 20).padding(.horizontal, 3) }

    private func toolModeButton(mode: DrawioCanvasToolMode, icon: String, tooltip: String) -> some View {
        let sel = canvasController.activeToolMode == mode
        return Button { withAnimation(AexusMotion.snappySpring) { canvasController.setToolMode(mode) } } label: {
            ZStack {
                if sel {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(AexusTokens.elevatedCard)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1).matchedGeometryEffect(id: "drawioActiveToolPill", in: toolModeNamespace)
                }
                Image(systemName: icon).font(.system(size: 13.5, weight: sel ? .semibold : .medium)).foregroundStyle(sel ? accentColor : AexusTokens.primaryInk)
            }.frame(width: 30, height: 28).contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 8, showHoverBackground: !sel)).aexusPointingHand().help(tooltip)
    }
}

private struct DockIconButton: View {
    let systemImage: String; var glyphText: String? = nil; let isActive: Bool; let showBadgeDot: Bool
    let accentColor: Color; let tooltip: String; let action: () -> Void
    @State private var isHovered = false
    var body: some View {
        let fg = isActive ? accentColor : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(isActive ? AexusTokens.selectedFill(accent: accentColor) : (isHovered ? AexusTokens.hoverFill : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).strokeBorder(isActive ? AexusTokens.selectedBorder(accent: accentColor) : .clear, lineWidth: 0.8))
                    .frame(width: 32, height: 32)
                    .overlay {
                        if let glyphText { Text(glyphText).font(.system(size: 13.5, weight: isActive ? .bold : .semibold, design: .rounded)).foregroundStyle(fg) }
                        else { Image(systemName: systemImage).font(.system(size: 14, weight: isActive ? .semibold : .medium)).foregroundStyle(fg) }
                    }
                if showBadgeDot { Circle().fill(accentColor).frame(width: 6, height: 6).offset(x: -3, y: 3) }
            }.contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .animation(AexusMotion.microHover, value: isHovered).animation(AexusMotion.snappySpring, value: isActive)
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 8.5, showHoverBackground: false)).onHover { isHovered = $0 }.aexusPointingHand().help(tooltip)
    }
}

private struct DockLabelPillButton: View {
    let systemImage: String; let title: String; let showsLabel: Bool; let isActive: Bool
    let showDot: Bool; let accentColor: Color; let tooltip: String; let action: () -> Void
    @State private var isHovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.system(size: showsLabel ? 12.5 : 13.5, weight: .semibold)).foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk)
                if showsLabel { Text(title).font(.system(size: 12, weight: isActive ? .semibold : .medium)).foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk).lineLimit(1) }
                if showDot { Circle().fill(accentColor).frame(width: 5.5, height: 5.5) }
            }.padding(.horizontal, showsLabel ? 9 : 8).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(isActive ? AexusTokens.selectedFill(accent: accentColor) : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.55))))
            .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).strokeBorder(isActive ? AexusTokens.selectedBorder(accent: accentColor) : (isHovered ? AexusTokens.hairline : .clear), lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .animation(AexusMotion.microHover, value: isHovered).animation(AexusMotion.snappySpring, value: isActive)
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8.5, showHoverBackground: false)).onHover { isHovered = $0 }.aexusPointingHand().help(tooltip)
    }
}
