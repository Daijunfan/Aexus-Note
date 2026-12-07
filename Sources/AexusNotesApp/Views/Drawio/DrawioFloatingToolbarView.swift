import SwiftUI
import AexusCore
import AexusGraph

/// Apple Freeform & Figma-grade floating glass creation dock for Draw.io Studio.
/// Eliminates the legacy web toolbar & left shape sidebar with tactile spring buttons,
/// `matchedGeometryEffect` active tool pill, 1-click shape creation, and on-demand stencil/style popovers.
public struct DrawioFloatingToolbarView: View {
    @ObservedObject public var canvasController: DrawioCanvasController
    @ObservedObject public var drawioStore: DrawioStudioStore
    public let accentColor: Color
    public let isDarkAppearance: Bool
    public let isCompact: Bool
    public let availableWidth: CGFloat?

    @ObservedObject private var l10n = AexusLocalization.shared
    @Namespace private var toolModeNamespace
    @State private var isStencilPopoverPresented: Bool = false
    @State private var isStylePopoverPresented: Bool = false

    public init(
        canvasController: DrawioCanvasController,
        drawioStore: DrawioStudioStore,
        accentColor: Color = Color(hex: "#F08705"),
        isDarkAppearance: Bool = false,
        isCompact: Bool = false,
        availableWidth: CGFloat? = nil
    ) {
        self.canvasController = canvasController
        self.drawioStore = drawioStore
        self.accentColor = accentColor
        self.isDarkAppearance = isDarkAppearance
        self.isCompact = isCompact
        self.availableWidth = availableWidth
    }

    private struct QuickShapeButtonSpec: Identifiable {
        let id: String
        let kind: DrawioQuickShapeKind
        let icon: String
        let glyphText: String?
        let tooltip: String

        init(
            id: String,
            kind: DrawioQuickShapeKind,
            icon: String,
            glyphText: String? = nil,
            tooltip: String
        ) {
            self.id = id
            self.kind = kind
            self.icon = icon
            self.glyphText = glyphText
            self.tooltip = tooltip
        }
    }

    private var primaryShapes: [QuickShapeButtonSpec] {
        [
            QuickShapeButtonSpec(id: "roundedCard", kind: .roundedCard, icon: "rectangle", tooltip: L10n.t("插入圆角模块卡片", "Insert Rounded Card")),
            QuickShapeButtonSpec(id: "pill", kind: .pill, icon: "capsule", tooltip: L10n.t("插入胶囊起止节点", "Insert Pill / Stage")),
            QuickShapeButtonSpec(id: "diamond", kind: .diamond, icon: "diamond", tooltip: L10n.t("插入条件判断菱形", "Insert Decision Diamond")),
            QuickShapeButtonSpec(id: "circle", kind: .circle, icon: "circle", tooltip: L10n.t("插入圆形状态节点", "Insert Circle / State")),
            QuickShapeButtonSpec(id: "database", kind: .database, icon: "cylinder.split.1x2", tooltip: L10n.t("插入数据库存储节点", "Insert Database")),
            QuickShapeButtonSpec(id: "text", kind: .text, icon: "text.alignleft", glyphText: "Aa", tooltip: L10n.t("插入纯文本批注", "Insert Text Label")),
            QuickShapeButtonSpec(id: "container", kind: .container, icon: "macwindow", tooltip: L10n.t("插入分组泳道框", "Insert Group / Swimlane"))
        ]
    }

    private enum DockTier {
        case fullWithLabels
        case fullIconsOnly
        case compactShapes
        case narrow
        case ultraNarrow
    }

    private var resolvedDockTier: DockTier {
        let width = availableWidth ?? (isCompact ? 680 : 1080)
        if width >= 960 && !isCompact {
            return .fullWithLabels
        } else if width >= 820 {
            return .fullIconsOnly
        } else if width >= 700 {
            return .compactShapes
        } else if width >= 460 {
            return .narrow
        } else {
            return .ultraNarrow
        }
    }

    public var body: some View {
        let _ = l10n.language
        let shapes = primaryShapes
        let tier = resolvedDockTier

        AexusFloatingGlassBar(
            cornerRadius: 15,
            horizontalPadding: 8,
            verticalPadding: 5
        ) {
            HStack(spacing: tier == .ultraNarrow ? 2.5 : 4) {
                toolModeSwitcher

                switch tier {
                case .fullWithLabels:
                    dockDivider
                    HStack(spacing: 2.5) {
                        ForEach(shapes) { item in
                            DockIconButton(
                                systemImage: item.icon,
                                glyphText: item.glyphText,
                                isActive: false,
                                showBadgeDot: false,
                                accentColor: accentColor,
                                tooltip: item.tooltip
                            ) {
                                canvasController.insertQuickShape(item.kind)
                            }
                        }
                        smartEdgeButton
                    }
                    dockDivider
                    inspectorAndTemplatePills(showsLabel: true)

                case .fullIconsOnly:
                    dockDivider
                    HStack(spacing: 2.5) {
                        ForEach(shapes) { item in
                            DockIconButton(
                                systemImage: item.icon,
                                glyphText: item.glyphText,
                                isActive: false,
                                showBadgeDot: false,
                                accentColor: accentColor,
                                tooltip: item.tooltip
                            ) {
                                canvasController.insertQuickShape(item.kind)
                            }
                        }
                        smartEdgeButton
                    }
                    dockDivider
                    inspectorAndTemplatePills(showsLabel: false)

                case .compactShapes:
                    dockDivider
                    HStack(spacing: 2.5) {
                        ForEach(shapes.prefix(4)) { item in
                            DockIconButton(
                                systemImage: item.icon,
                                glyphText: item.glyphText,
                                isActive: false,
                                showBadgeDot: false,
                                accentColor: accentColor,
                                tooltip: item.tooltip
                            ) {
                                canvasController.insertQuickShape(item.kind)
                            }
                        }
                        moreShapesMenu(shapes: Array(shapes.dropFirst(4)))
                        smartEdgeButton
                    }
                    dockDivider
                    inspectorAndTemplatePills(showsLabel: false)

                case .narrow:
                    dockDivider
                    moreShapesMenu(shapes: shapes, includeSmartEdge: true)
                    dockDivider
                    inspectorAndTemplatePills(showsLabel: false)

                case .ultraNarrow:
                    moreShapesMenu(shapes: shapes, includeSmartEdge: true)
                    compactOverflowToolsMenu
                }
            }
            .fixedSize(horizontal: true, vertical: true)
        }
    }

    private var toolModeSwitcher: some View {
        HStack(spacing: 2) {
            toolModeButton(
                mode: .select,
                icon: "cursorarrow",
                tooltip: L10n.t("选择与移动工具 (V)", "Select & Move Tool (V)")
            )
            toolModeButton(
                mode: .pan,
                icon: "hand.raised",
                tooltip: L10n.t("抓手平移画布 (H / 按住空格 Space)", "Hand Pan Tool (H / Hold Space)")
            )
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AexusTokens.subtleControlFill.opacity(0.65))
        )
    }

    private var smartEdgeButton: some View {
        DockIconButton(
            systemImage: "point.topleft.down.curvedto.point.bottomright.up",
            isActive: canvasController.activeToolMode == .connect,
            showBadgeDot: false,
            accentColor: accentColor,
            tooltip: canvasController.selectionCount >= 2
                ? L10n.t("一键正交连线选中的多个节点", "Connect Selected Shapes")
                : L10n.t("智能连线模式 (C — 依次点击两个形状即可连线)", "Smart Connect Mode (C — Click Two Shapes)")
        ) {
            canvasController.insertQuickShape(.smartEdge)
        }
    }

    private func moreShapesMenu(shapes: [QuickShapeButtonSpec], includeSmartEdge: Bool = false) -> some View {
        Menu {
            ForEach(shapes) { item in
                Button {
                    canvasController.insertQuickShape(item.kind)
                } label: {
                    Label(item.tooltip, systemImage: item.icon)
                }
            }
            if includeSmartEdge {
                Divider()
                Button {
                    canvasController.insertQuickShape(.smartEdge)
                } label: {
                    Label(L10n.t("智能正交连线", "Smart Connector"), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                }
            }
        } label: {
            Image(systemName: "plus.square.on.square")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 30, height: 30)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .tint(AexusTokens.secondaryInk)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("插入形状", "Insert Shape"))
    }

    private var compactOverflowToolsMenu: some View {
        Menu {
            Button {
                isStencilPopoverPresented = true
            } label: {
                Label(L10n.t("图形库", "Shapes"), systemImage: "square.on.circle")
            }
            Button {
                isStylePopoverPresented = true
            } label: {
                Label(L10n.t("样式排版", "Style"), systemImage: "paintbrush.pointed")
            }
            Button {
                drawioStore.isTemplateGalleryPresented = true
            } label: {
                Label(L10n.t("模板", "Templates"), systemImage: "sparkles.rectangle.stack")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(AexusTokens.secondaryInk)
                .frame(width: 28, height: 30)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(AexusTokens.secondaryInk)
        .fixedSize()
        .aexusPointingHand()
        .help(L10n.t("图形库、样式与模板", "Shapes, Style & Templates"))
        .popover(isPresented: $isStencilPopoverPresented, arrowEdge: .top) {
            DrawioStencilPopoverView(
                canvasController: canvasController,
                accentColor: accentColor,
                onDismiss: {
                    isStencilPopoverPresented = false
                }
            )
        }
        .popover(isPresented: $isStylePopoverPresented, arrowEdge: .top) {
            DrawioStyleInspectorPopover(
                canvasController: canvasController,
                drawioStore: drawioStore,
                accentColor: accentColor,
                onDismiss: {
                    isStylePopoverPresented = false
                }
            )
        }
    }

    private func inspectorAndTemplatePills(showsLabel: Bool) -> some View {
        HStack(spacing: 3) {
            DockLabelPillButton(
                systemImage: "square.on.circle",
                title: L10n.t("图形库", "Shapes"),
                showsLabel: showsLabel,
                isActive: isStencilPopoverPresented || canvasController.isAdvancedShapeDrawerVisible,
                showDot: canvasController.isAdvancedShapeDrawerVisible,
                accentColor: accentColor,
                tooltip: L10n.t("打开精选图形面板与完整专业元件抽屉", "Open curated shapes & full stencil drawer")
            ) {
                isStencilPopoverPresented.toggle()
            }
            .popover(isPresented: $isStencilPopoverPresented, arrowEdge: .top) {
                DrawioStencilPopoverView(
                    canvasController: canvasController,
                    accentColor: accentColor,
                    onDismiss: {
                        isStencilPopoverPresented = false
                    }
                )
            }

            DockLabelPillButton(
                systemImage: "paintbrush.pointed",
                title: L10n.t("样式排版", "Style"),
                showsLabel: showsLabel,
                isActive: isStylePopoverPresented,
                showDot: isStylePopoverPresented,
                accentColor: accentColor,
                tooltip: L10n.t("语义配色、线宽圆角、对齐分布与自动排版", "Colors, stroke, alignment & auto-layout")
            ) {
                isStylePopoverPresented.toggle()
            }
            .popover(isPresented: $isStylePopoverPresented, arrowEdge: .top) {
                DrawioStyleInspectorPopover(
                    canvasController: canvasController,
                    drawioStore: drawioStore,
                    accentColor: accentColor,
                    onDismiss: {
                        isStylePopoverPresented = false
                    }
                )
            }

            DockLabelPillButton(
                systemImage: "sparkles.rectangle.stack",
                title: L10n.t("模板", "Templates"),
                showsLabel: showsLabel,
                isActive: drawioStore.isTemplateGalleryPresented,
                showDot: false,
                accentColor: accentColor,
                tooltip: L10n.t("从内置节点流图模板新建", "Create from built-in Node Flow templates")
            ) {
                drawioStore.isTemplateGalleryPresented = true
            }
        }
    }

    private var dockDivider: some View {
        Rectangle()
            .fill(AexusTokens.hairline)
            .frame(width: 1, height: 20)
            .padding(.horizontal, 3)
    }

    private func toolModeButton(
        mode: DrawioCanvasToolMode,
        icon: String,
        tooltip: String
    ) -> some View {
        let isSelected = canvasController.activeToolMode == mode
        return Button {
            withAnimation(AexusMotion.snappySpring) {
                canvasController.setToolMode(mode)
            }
        } label: {
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AexusTokens.elevatedCard)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(AexusTokens.selectedBorder(accent: accentColor), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
                        .matchedGeometryEffect(id: "drawioActiveToolPill", in: toolModeNamespace)
                }

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accentColor : AexusTokens.primaryInk)
            }
            .frame(width: 30, height: 28)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 8, showHoverBackground: !isSelected))
        .aexusPointingHand()
        .help(tooltip)
    }
}

// MARK: - Dock Tactile Icon & Pill Primitives

private struct DockIconButton: View {
    let systemImage: String
    var glyphText: String? = nil
    let isActive: Bool
    let showBadgeDot: Bool
    let accentColor: Color
    let tooltip: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        let foreground = isActive
            ? accentColor
            : (isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isActive
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .strokeBorder(
                                isActive ? AexusTokens.selectedBorder(accent: accentColor) : Color.clear,
                                lineWidth: 0.8
                            )
                    )
                    .frame(width: 32, height: 32)
                    .overlay {
                        if let glyphText {
                            Text(glyphText)
                                .font(.system(size: 13.5, weight: isActive ? .bold : .semibold, design: .rounded))
                                .foregroundStyle(foreground)
                        } else {
                            Image(systemName: systemImage)
                                .font(.system(size: 14, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(foreground)
                        }
                    }

                if showBadgeDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                        .offset(x: -3, y: 3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .animation(AexusMotion.microHover, value: isHovered)
            .animation(AexusMotion.snappySpring, value: isActive)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 8.5, showHoverBackground: false))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(tooltip)
    }
}

private struct DockLabelPillButton: View {
    let systemImage: String
    let title: String
    let showsLabel: Bool
    let isActive: Bool
    let showDot: Bool
    let accentColor: Color
    let tooltip: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: showsLabel ? 12.5 : 13.5, weight: .semibold))
                    .foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk)

                if showsLabel {
                    Text(title)
                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? accentColor : AexusTokens.primaryInk)
                        .lineLimit(1)
                }

                if showDot {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.horizontal, showsLabel ? 9 : 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isActive
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.55))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(
                        isActive
                            ? AexusTokens.selectedBorder(accent: accentColor)
                            : (isHovered ? AexusTokens.hairline : Color.clear),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
            .animation(AexusMotion.microHover, value: isHovered)
            .animation(AexusMotion.snappySpring, value: isActive)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8.5, showHoverBackground: false))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
        .help(tooltip)
    }
}
