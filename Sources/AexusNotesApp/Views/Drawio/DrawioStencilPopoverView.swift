import SwiftUI
import AexusCore
import AexusGraph

/// On-demand Apple Freeform-inspired stencil palette popover for Draw.io Studio.
/// Provides categorized, zero-clutter 1-click insertion of modern scientific & architecture shapes,
/// plus a clean toggle for power users to reveal the full 2,700+ offline Draw.io stencil drawer when needed.
public struct DrawioStencilPopoverView: View {
    @ObservedObject public var canvasController: DrawioCanvasController
    public let accentColor: Color
    public let onDismiss: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var searchText: String = ""

    public init(
        canvasController: DrawioCanvasController,
        accentColor: Color = Color(hex: "#F08705"),
        onDismiss: @escaping () -> Void
    ) {
        self.canvasController = canvasController
        self.accentColor = accentColor
        self.onDismiss = onDismiss
    }

    private enum StencilCategory: String, CaseIterable {
        case basic
        case flow
        case infra

        var displayName: String {
            switch self {
            case .basic: return L10n.t("基础节点与容器", "Basic Shapes & Groups")
            case .flow: return L10n.t("流程与算法算子", "Flowchart & Operators")
            case .infra: return L10n.t("系统组件与连线", "Systems & Connectors")
            }
        }
    }

    private struct StencilItem: Identifiable {
        var id: String { kind.rawValue }
        let kind: DrawioQuickShapeKind
        let title: String
        let icon: String
        let glyphText: String?
        let tintHex: String
        let category: StencilCategory

        init(
            kind: DrawioQuickShapeKind,
            title: String,
            icon: String,
            glyphText: String? = nil,
            tintHex: String,
            category: StencilCategory
        ) {
            self.kind = kind
            self.title = title
            self.icon = icon
            self.glyphText = glyphText
            self.tintHex = tintHex
            self.category = category
        }
    }

    private var catalog: [StencilItem] {
        [
            // 1. Basic Shapes & Groups
            StencilItem(kind: .roundedCard, title: L10n.t("圆角卡片", "Rounded Card"), icon: "rectangle", tintHex: "#3B82F6", category: .basic),
            StencilItem(kind: .rectangle, title: L10n.t("标准矩形", "Rectangle"), icon: "square", tintHex: "#64748B", category: .basic),
            StencilItem(kind: .pill, title: L10n.t("胶囊阶段", "Pill Stage"), icon: "capsule", tintHex: "#2563EB", category: .basic),
            StencilItem(kind: .text, title: L10n.t("纯文本", "Text Label"), icon: "text.alignleft", glyphText: "Aa", tintHex: "#475569", category: .basic),
            StencilItem(kind: .callout, title: L10n.t("高亮批注", "Callout"), icon: "bubble.left.fill", tintHex: "#D97706", category: .basic),
            StencilItem(kind: .container, title: L10n.t("分组泳道框", "Swimlane"), icon: "macwindow", tintHex: "#6366F1", category: .basic),

            // 2. Flowchart & Operators
            StencilItem(kind: .diamond, title: L10n.t("条件菱形", "Decision"), icon: "diamond", tintHex: "#F59E0B", category: .flow),
            StencilItem(kind: .circle, title: L10n.t("状态圆点", "Circle"), icon: "circle", tintHex: "#10B981", category: .flow),
            StencilItem(kind: .parallelogram, title: L10n.t("数据 I/O", "Data I/O"), icon: "skew", tintHex: "#0D9488", category: .flow),
            StencilItem(kind: .hexagon, title: L10n.t("核心算子", "Operator"), icon: "hexagon", tintHex: "#EC4899", category: .flow),
            StencilItem(kind: .queue, title: L10n.t("消息总线", "Queue / Bus"), icon: "rectangle.split.3x1", tintHex: "#CA8A04", category: .flow),
            StencilItem(kind: .document, title: L10n.t("论文 / 文档", "Document"), icon: "doc.text", tintHex: "#EA580C", category: .flow),

            // 3. Systems & Connectors
            StencilItem(kind: .database, title: L10n.t("数据库", "Database"), icon: "cylinder.split.1x2", tintHex: "#8B5CF6", category: .infra),
            StencilItem(kind: .cloud, title: L10n.t("云端集群", "Cloud / API"), icon: "cloud", tintHex: "#0284C7", category: .infra),
            StencilItem(kind: .actor, title: L10n.t("角色 / Agent", "Actor / Agent"), icon: "person.crop.circle", tintHex: "#2563EB", category: .infra),
            StencilItem(kind: .smartEdge, title: L10n.t("正交连线", "Connector"), icon: "point.topleft.down.curvedto.point.bottomright.up", tintHex: "#475569", category: .infra)
        ]
    }

    private var filteredItems: [StencilItem] {
        let all = catalog
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.title.lowercased().contains(q)
                || $0.category.displayName.lowercased().contains(q)
                || $0.kind.rawValue.lowercased().contains(q)
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    public var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 12) {
            // Search Bar
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AexusTokens.secondaryInk)

                TextField(L10n.t("搜索图形组件…", "Search shapes…"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onExitCommand {
                        if !searchText.isEmpty {
                            searchText = ""
                        } else {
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
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .fill(AexusTokens.subtleControlFill)
            )

            // Categorized Shape Grid
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(StencilCategory.allCases, id: \.self) { cat in
                        let items = filteredItems.filter { $0.category == cat }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(cat.displayName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AexusTokens.secondaryInk)
                                    .padding(.horizontal, 2)

                                LazyVGrid(columns: columns, spacing: 7) {
                                    ForEach(items) { item in
                                        StencilTileButton(
                                            title: item.title,
                                            icon: item.icon,
                                            glyphText: item.glyphText,
                                            tintColor: Color(hex: item.tintHex)
                                        ) {
                                            canvasController.insertQuickShape(item.kind)
                                            onDismiss()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if filteredItems.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                            Text(L10n.t("未找到匹配的常用图形", "No matching quick shapes"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AexusTokens.secondaryInk)
                            Text(L10n.t("可开启下方专业元件库搜索全部 2,700+ 图标", "Enable the full stencil drawer below for 2,700+ shapes"))
                                .font(.system(size: 11))
                                .foregroundStyle(AexusTokens.tertiaryInk)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                    }
                }
            }
            .frame(maxHeight: 310)

            Divider()
                .opacity(0.5)

            // On-Demand Full Professional Stencil Drawer Switch
            HStack(spacing: 10) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canvasController.isAdvancedShapeDrawerVisible ? accentColor : AexusTokens.secondaryInk)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(L10n.t("专业完整元件抽屉", "Full Stencil Drawer"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                    Text(L10n.t("按需显示 UML / AWS / K8s / 电路元件库", "Show UML, AWS, K8s & engineering stencils"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { canvasController.isAdvancedShapeDrawerVisible },
                    set: { canvasController.setAdvancedShapeDrawerVisible($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accentColor)
            }
            .padding(.horizontal, 4)
        }
        .padding(14)
        .frame(width: 334)
    }
}

private struct StencilTileButton: View {
    let title: String
    let icon: String
    var glyphText: String? = nil
    let tintColor: Color
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tintColor.opacity(isHovered ? 0.18 : 0.11))
                        .frame(width: 36, height: 32)
                    if let glyphText {
                        Text(glyphText)
                            .font(.system(size: 14.5, weight: .bold, design: .rounded))
                            .foregroundStyle(tintColor)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tintColor)
                    }
                }

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? tintColor.opacity(0.42) : AexusTokens.hairline, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(AexusMotion.microHover, value: isHovered)
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.95, cornerRadius: 10, showHoverBackground: false))
        .onHover { isHovered = $0 }
        .aexusPointingHand()
    }
}
