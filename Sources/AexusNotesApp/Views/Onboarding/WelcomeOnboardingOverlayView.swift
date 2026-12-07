import SwiftUI
import AexusCore

/// Crisp, lightweight frosted-glass welcome onboarding sheet for Aexus-Note.
public struct WelcomeOnboardingOverlayView: View {
    public static let completedStorageKey = "aexus.onboarding.completed.v2"

    public let appState: AppState?
    @AppStorage(Self.completedStorageKey) private var hasCompletedOnboarding: Bool = false

    public init(appState: AppState? = nil) {
        self.appState = appState
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(appState?.sidebarStore.accessibleAccentColor ?? .orange)
                    Text(L10n.t("欢迎使用 Aexus-Note", "Welcome to Aexus-Note"))
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Text(L10n.t("笔记、白板与知识图谱，三位一体的原生 macOS 工作台。", "Notes, Draw.io Pad, and Topology Map — one native macOS workspace."))
                        .font(.system(size: 13))
                        .foregroundStyle(AppleNotesTheme.secondaryText)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 12) {
                    featureRow(
                        icon: "doc.richtext",
                        color: .orange,
                        title: L10n.t("Notes · 富文本与 Notion 块页面", "Notes · Rich Notes & Notion Block Pages"),
                        subtitle: L10n.t("支持 Markdown、LaTeX 公式、页内任务、多列排版与智能取色菜单。", "Markdown, LaTeX math, inline tasks, multi-column blocks, and smart color menus.")
                    )
                    featureRow(
                        icon: "rectangle.3.group",
                        color: .blue,
                        title: L10n.t("Pad · 离线 Draw.io 节点流图", "Pad · Offline Draw.io Diagrams"),
                        subtitle: L10n.t("原生级 Draw.io 体验，双击节点呼出独立笔记浮窗，支持代码双向同步。", "Full offline Draw.io engine with decoupled floating note windows and live DSL.")
                    )
                    featureRow(
                        icon: "point.3.connected.trianglepath.dotted",
                        color: .purple,
                        title: L10n.t("Map · 120Hz 知识拓扑图谱", "Map · 120Hz Topology Maps"),
                        subtitle: L10n.t("单手柄拖拽连线、全曲线样式编辑、独立解耦笔记与拓扑代码一键渲染。", "Single-handle connections, full-curve edge editing, decoupled notes, and code render.")
                    )
                }
                .padding(16)
                .background(AppleNotesTheme.secondarySurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 12) {
                    Button(L10n.t("空白开始", "Start Blank")) {
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .aexusPointingHand()

                    Button(L10n.t("开始使用", "Get Started")) {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(appState?.sidebarStore.accessibleAccentColor ?? .orange)
                    .aexusPointingHand()
                }
            }
            .padding(28)
            .frame(width: 480)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
        }
    }

    private func featureRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
            }
        }
    }

    private func dismiss() {
        hasCompletedOnboarding = true
        appState?.sidebarStore.isOnboardingPresented = false
    }
}
