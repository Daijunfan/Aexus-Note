import SwiftUI
import AppKit
import AexusCore
import AexusStudy
import AexusGraph

// MARK: - Commercial First-Launch Frosted-Glass Welcome Onboarding Flow

/// Apple Freeform / Craft-caliber 3-step interactive frosted-glass welcome showcase.
/// Persists completion via `@AppStorage("aexus.onboarding.completed.v2")` and supports
/// on-demand re-presentation from Help menu / Toolbar / Shortcut HUD.
public struct WelcomeOnboardingOverlayView: View {
    public static let completedStorageKey = "aexus.onboarding.completed.v2"

    public let appState: AppState?
    @ObservedObject private var observedSidebarStore: SidebarStore
    @ObservedObject private var l10n = AexusLocalization.shared
    private let externalIsPresented: Binding<Bool>?
    public let onExploreSampleWorkspace: (() -> Void)?
    public let onStartBlankWorkspace: (() -> Void)?
    public let onOpenShortcutCheatSheet: (() -> Void)?

    @AppStorage(Self.completedStorageKey) private var hasCompletedOnboarding: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var stepPillNamespace
    @Namespace private var previewCanvasNamespace

    @State private var currentStepIndex: Int = 0
    @State private var isDismissing: Bool = false
    @State private var isSkipHovered: Bool = false
    @State private var isNextStepHovered: Bool = false
    @State private var hoveredHighlightIndex: Int? = nil
    @State private var isShortcutLinkHovered: Bool = false
    @State private var keyMonitor: Any? = nil

    // Interactive Step 1 Micro-Sandbox State (Live Math & WikiLinks)
    @State private var selectedMathPresetIndex: Int = 0
    @State private var demoChecklistDone: Set<Int> = [0]
    @State private var hoveredWikiLink: Bool = false

    // Interactive Step 2 Micro-Sandbox State (Super Reader Highlight & Mind Map Excerpt Jump-Back)
    @State private var activeHighlightHex: String = "#FFD60A"
    @State private var selectedReaderFormatIndex: Int = 0
    @State private var isDemoJumpBackActive: Bool = false

    // Interactive Step 3 Micro-Sandbox State (Unified Pad: Mind Map, Node Flow, Note Topology)
    @State private var activeStudioPreviewTab: StudioPreviewKind = .mindMap

    private enum StudioPreviewKind: String, CaseIterable, Identifiable {
        case mindMap
        case nodeFlow
        case topology

        var id: String { rawValue }

        var title: String {
            switch self {
            case .mindMap: return L10n.t("思维导图", "Mind Map")
            case .nodeFlow: return L10n.t("节点流图", "Node Flow")
            case .topology: return L10n.t("笔记拓扑", "Note Topology")
            }
        }

        var icon: String {
            switch self {
            case .mindMap: return "arrow.triangle.branch"
            case .nodeFlow: return "flowchart"
            case .topology: return "point.3.connected.trianglepath.dotted"
            }
        }
    }

    private struct OnboardingSlideSpec: Identifiable {
        let id: Int
        let badgeText: String
        let icon: String
        let accentHex: String
        let headline: String
        let description: String
        let highlights: [(icon: String, label: String, kbd: String?)]
    }

    private var slides: [OnboardingSlideSpec] {
        [
            OnboardingSlideSpec(
                id: 0,
                badgeText: L10n.t("01 · Notes 极速富文本 × 实时数学笔记", "01 · Notes · Rich Text × Live Math"),
                icon: "function",
                accentHex: "#E5A900",
                headline: L10n.t("像写纸面笔记一样自然，输入 = 即刻推演", "Write like paper, type = to calculate live"),
                description: L10n.t(
                    "原生 120Hz 排版手感，支持多级文件夹树、五色柔和荧光笔、变量链式实时计算、LaTeX 公式块与 [[双向链接]] 知识网络。",
                    "Native 120Hz writing feel with nested folders, soft highlighters, chained live math variables, LaTeX blocks, and [[wikilink]] knowledge networks."
                ),
                highlights: [
                    ("equal.square.fill", L10n.t("变量链式自动求值", "Live Chained Math"), "="),
                    ("link.circle.fill", L10n.t("跨笔记双链回链", "Bidirectional Links"), "[["),
                    ("magnifyingglass.circle.fill", L10n.t("毫秒级 FTS5 + OCR 搜索", "FTS5 + OCR Search"), "⌘K")
                ]
            ),
            OnboardingSlideSpec(
                id: 1,
                badgeText: L10n.t("02 · Reader 超级阅读器 × 思维导图摘录", "02 · Reader · Super Reader × Mind Map"),
                icon: "book.pages.fill",
                accentHex: "#007AFF",
                headline: L10n.t("全格式沉浸精读，划词即刻沉淀为思维导图", "Read any format, turn highlights into Mind Maps"),
                description: L10n.t(
                    "纯净无干扰超级阅读器直读 PDF / EPUB / 网页 HTML / Markdown / RTF / DOCX / 图片，划词高亮或框选图表即刻生成导图摘录节点，一键精准回跳原文。",
                    "Distraction-free Super Reader opens PDF, EPUB, Web HTML, Markdown, RTF, DOCX, and images. Highlight passages or snip figures directly into Mind Map excerpts with one-click jump-back."
                ),
                highlights: [
                    ("doc.on.doc.fill", L10n.t("全格式文档与网页精读", "PDF / EPUB / Web / MD"), "⌘6"),
                    ("highlighter", L10n.t("多色划词与图表框选", "Highlights & Snips"), nil),
                    ("arrow.triangle.branch", L10n.t("同步思维导图并回跳原文", "Mind Map & Jump-Back"), nil)
                ]
            ),
            OnboardingSlideSpec(
                id: 2,
                badgeText: L10n.t("03 · Pad 统一视觉画板", "03 · Pad · Unified Visual Canvas"),
                icon: "scribble.variable",
                accentHex: "#AF52DE",
                headline: L10n.t("思维导图、节点流图与笔记拓扑三合一", "Mind Map, Node Flow & Note Topology in one Pad"),
                description: L10n.t(
                    "在统一 Pad 画板中无缝切换 120Hz 思维导图、无边框节点流图（支持图形绑定笔记、双击直达与 ⌘[ 一键返回）以及全库笔记拓扑星系。",
                    "Switch seamlessly inside Pad between 120Hz Mind Maps, borderless Node Flow canvases (bind shapes to notes, double-click to open, ⌘[ to return), and vault-wide Note Topology."
                ),
                highlights: [
                    ("arrow.triangle.branch", L10n.t("思维导图 · 7 大结构", "Mind Map · 7 Layouts"), "⌘8"),
                    ("flowchart.fill", L10n.t("节点流图 · 绑定笔记", "Node Flow · Bound Notes"), "⌘5"),
                    ("point.3.connected.trianglepath.dotted", L10n.t("笔记拓扑 · 双链星系", "Note Topology · Graph"), "⌘4")
                ]
            )
        ]
    }

    /// Automatic first-launch & optional external binding initializer.
    public init(
        appState: AppState? = nil,
        isPresented: Binding<Bool>? = nil,
        onExploreSampleWorkspace: (() -> Void)? = nil,
        onStartBlankWorkspace: (() -> Void)? = nil,
        onOpenShortcutCheatSheet: (() -> Void)? = nil
    ) {
        self.appState = appState
        self._observedSidebarStore = ObservedObject(wrappedValue: appState?.sidebarStore ?? SidebarStore())
        self.externalIsPresented = isPresented
        self.onExploreSampleWorkspace = onExploreSampleWorkspace
        self.onStartBlankWorkspace = onStartBlankWorkspace
        self.onOpenShortcutCheatSheet = onOpenShortcutCheatSheet
    }

    private var isAutomatedAuditOrTestEnvironment: Bool {
        let env = ProcessInfo.processInfo.environment
        if let auditDir = env["AEXUS_AUDIT_DIR"], !auditDir.isEmpty { return true }
        if let fusionDir = env["AEXUS_FUSION_AUDIT_DIR"], !fusionDir.isEmpty { return true }
        if let commercialDir = env["AEXUS_COMMERCIAL_AUDIT_DIR"], !commercialDir.isEmpty { return true }
        if env["XCTestConfigurationFilePath"] != nil { return true }
        if env["AEXUS_SKIP_ONBOARDING"] != nil { return true }
        return false
    }

    private var shouldShowOverlay: Bool {
        if isDismissing { return false }
        if let externalIsPresented {
            return externalIsPresented.wrappedValue
        }
        if observedSidebarStore.isOnboardingPresented {
            return true
        }
        if appState != nil {
            return false
        }
        if isAutomatedAuditOrTestEnvironment {
            return false
        }
        return !hasCompletedOnboarding
    }

    private var activeSlide: OnboardingSlideSpec {
        let currentSlides = slides
        return currentSlides[min(max(0, currentStepIndex), currentSlides.count - 1)]
    }

    private var slideAccent: Color {
        Color(hex: activeSlide.accentHex)
    }

    public var body: some View {
        let _ = l10n.language
        Group {
            if shouldShowOverlay {
                overlayContent
            }
        }
    }

    private var overlayContent: some View {
        GeometryReader { geo in
            let horizontalInset: CGFloat = geo.size.width < 680 ? 24 : 40
            let verticalInset: CGFloat = geo.size.height < 600 ? 22 : 32
            let cardWidth = min(720, max(320, geo.size.width - horizontalInset))
            let cardHeight = min(544, max(340, geo.size.height - verticalInset))
            let stageHeight = min(214, max(142, round(cardHeight * 0.37)))

            ZStack {
                // Calm vignette backdrop (tap outside to start gently without trapping user)
                Button {
                    completeAndClose(seedShowcase: false)
                } label: {
                    Color.black.opacity(colorScheme == .dark ? 0.46 : 0.22)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("跳过欢迎引导背景遮罩", "Skip welcome tour backdrop"))

                VStack(spacing: 0) {
                    topBar

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            interactiveStageSection(height: stageHeight)
                                .padding(.horizontal, cardWidth < 580 ? 16 : 24)
                                .padding(.top, 2)

                            copyAndHighlightsSection(cardWidth: cardWidth)
                                .padding(.horizontal, cardWidth < 580 ? 18 : 26)
                                .padding(.top, cardHeight < 515 ? 12 : 16)
                                .padding(.bottom, 12)
                        }
                    }

                    HairlineDivider(axis: .horizontal)

                    bottomActionFooter
                }
                .frame(width: cardWidth, height: cardHeight)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: AexusTokens.Radius.xxl, style: .continuous)
                            .fill(
                                colorScheme == .dark
                                    ? AexusTokens.elevatedCard
                                    : AexusTokens.canvasPaper
                            )

                        // Subtle top-corner ambient tint matching current feature card
                        RadialGradient(
                            colors: [
                                slideAccent.opacity(colorScheme == .dark ? 0.09 : 0.06),
                                Color.clear
                            ],
                            center: .topLeading,
                            startRadius: 12,
                            endRadius: 320
                        )
                        .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.xxl, style: .continuous))
                        .allowsHitTesting(false)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.xxl, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xxl, style: .continuous)
                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 26, x: 0, y: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .transition(
            reduceMotion
                ? .opacity
                : .scale(scale: 0.96).combined(with: .opacity)
        )
        .zIndex(95)
        .onAppear {
            currentStepIndex = 0
            installKeyboardNavigation()
        }
        .onDisappear {
            removeKeyboardNavigation()
        }
    }

    // MARK: - Top Step Switcher & Gentle Skip

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AppleNotesTheme.goldenYellow.opacity(0.18))
                        .frame(width: 28, height: 28)
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppleNotesTheme.goldenYellow)
                }
                Text("Aexus-Note")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AexusTokens.primaryInk)
            }

            Spacer()

            // Interactive 3-step pill switcher
            HStack(spacing: 6) {
                ForEach(slides) { slide in
                    let isSelected = slide.id == currentStepIndex
                    Button {
                        withAnimation(AexusMotion.showcaseSpring) {
                            currentStepIndex = slide.id
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: slide.icon)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("0\(slide.id + 1)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                        .foregroundStyle(isSelected ? Color(hex: slide.accentHex) : AexusTokens.secondaryInk)
                        .padding(.horizontal, isSelected ? 11 : 8.5)
                        .padding(.vertical, 5)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(Color(hex: slide.accentHex).opacity(0.15))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color(hex: slide.accentHex).opacity(0.38), lineWidth: 0.8)
                                    )
                                    .matchedGeometryEffect(id: "onboarding_step_pill", in: stepPillNamespace)
                            } else {
                                Capsule(style: .continuous)
                                    .fill(AexusTokens.subtleControlFill.opacity(0.75))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                    .help(slide.badgeText)
                }
            }

            Spacer()

            Button {
                completeAndClose(seedShowcase: false)
            } label: {
                Text(L10n.t("跳过", "Skip"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSkipHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSkipHovered ? AexusTokens.hoverFill : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isSkipHovered = hovering
                }
            }
            .help(L10n.t("关闭引导直接进入应用 (Esc)", "Close tour and enter app (Esc)"))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: - Interactive Live Preview Stage (3 Interactive Micro-Sandboxes)

    private func interactiveStageSection(height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                .fill(
                    colorScheme == .dark
                        ? AexusTokens.sidebarSurface.opacity(0.92)
                        : AexusTokens.warmCanvasBackdrop
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.xl, style: .continuous)
                        .strokeBorder(AexusTokens.hairline, lineWidth: 0.85)
                )

            Group {
                switch currentStepIndex {
                case 0:
                    stepOneMathAndNotesSandbox
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 16)), removal: .opacity.combined(with: .offset(x: -16))))
                case 1:
                    stepTwoSuperReaderSandbox
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 16)), removal: .opacity.combined(with: .offset(x: -16))))
                default:
                    stepThreeVisualCanvasSandbox
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 16)), removal: .opacity.combined(with: .offset(x: -16))))
                }
            }
            .padding(height < 190 ? 13 : 17)
        }
        .frame(height: height)
        .clipped()
    }

    // Step 1 Interactive Sandbox: Clickable Live Math + Checklist + WikiLink
    private var stepOneMathAndNotesSandbox: some View {
        let mathExamples: [(label: String, expr: String, ans: String)] = [
            (L10n.t("月度预算", "Monthly Budget"), "total = 2400 + 185 + 650 =", "3235"),
            (L10n.t("年化复利", "Compound Growth"), "growth = 1200 * 1.08^3 =", "1511.65"),
            (L10n.t("研发利润率", "Gross Margin"), "margin = (480 - 312) / 480 * 100 =", "35%")
        ]
        let currentMath = mathExamples[selectedMathPresetIndex]

        return HStack(spacing: 14) {
            // Left: Simulated Paper Note with Live Math & Highlights
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: "#FF5F57")).frame(width: 7.5, height: 7.5)
                    Circle().fill(Color(hex: "#FEBC2E")).frame(width: 7.5, height: 7.5)
                    Circle().fill(Color(hex: "#28C840")).frame(width: 7.5, height: 7.5)
                    Spacer()
                    Text(L10n.t("点击切换算式实时验算", "Click presets to calculate live"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                }

                // Preset math selector chips
                HStack(spacing: 5) {
                    ForEach(Array(mathExamples.enumerated()), id: \.offset) { idx, item in
                        let active = idx == selectedMathPresetIndex
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                selectedMathPresetIndex = idx
                            }
                        } label: {
                            Text(item.label)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? Color(hex: "#E5A900") : AexusTokens.secondaryInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(active ? Color(hex: "#E5A900").opacity(0.16) : AexusTokens.subtleControlFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .aexusPointingHand()
                    }
                }

                // Live Math Line
                HStack(spacing: 6) {
                    Text(currentMath.expr)
                        .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(AexusTokens.primaryInk)
                    Text(currentMath.ans)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: "#E5A900"))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(hex: "#E5A900").opacity(0.15), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))

                // Interactive WikiLink & Sequoia Highlight Demo
                HStack(spacing: 6) {
                    Text(L10n.t("关联笔记：", "Linked Note:"))
                        .font(.system(size: 12))
                        .foregroundStyle(AexusTokens.secondaryInk)

                    Text(L10n.t("[[系统架构与笔记拓扑]]", "[[Architecture & Note Topology]]"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(hex: "#E5A900"))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(Color(hex: "#E5A900").opacity(hoveredWikiLink ? 0.22 : 0.12))
                        )
                        .onHover { hoveredWikiLink = $0 }
                        .aexusPointingHand()

                    Spacer()
                }
            }
            .frame(maxWidth: .infinity)

            HairlineDivider(axis: .vertical)

            // Right: Interactive Checklist Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(L10n.t("交互式待办清单", "Interactive Checklist"), systemImage: "checklist")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(AexusTokens.secondaryInk)
                    Spacer()
                    Text("\(demoChecklistDone.count)/3")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(hex: "#34C759"))
                }

                ForEach(
                    Array([
                        L10n.t("体验实时变量求值 =", "Try live variable math ="),
                        L10n.t("点击勾选完成待办事项", "Check off action items"),
                        L10n.t("按 ⌘K 检索全库与 OCR", "Press ⌘K for FTS5 + OCR")
                    ].enumerated()),
                    id: \.offset
                ) { idx, title in
                    let checked = demoChecklistDone.contains(idx)
                    Button {
                        withAnimation(AexusMotion.snappySpring) {
                            if checked {
                                demoChecklistDone.remove(idx)
                            } else {
                                demoChecklistDone.insert(idx)
                            }
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(checked ? Color(hex: "#E5A900") : AexusTokens.tertiaryInk)
                            Text(title)
                                .font(.system(size: 12, weight: .medium))
                                .strikethrough(checked, color: AexusTokens.tertiaryInk)
                                .foregroundStyle(checked ? AexusTokens.tertiaryInk : AexusTokens.primaryInk)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                }
            }
            .frame(width: 225)
        }
    }

    // Step 2 Interactive Sandbox: Super Reader Multi-Format & Highlight -> Mind Map Excerpt Jump-Back
    private var stepTwoSuperReaderSandbox: some View {
        let highlightColor = Color(hex: activeHighlightHex)
        let swatches = ["#FFD60A", "#34C759", "#007AFF", "#AF52DE", "#FF9500"]
        let formats = ["PDF", "EPUB", "Web HTML", "MD"]
        let activeFormat = formats[selectedReaderFormatIndex % formats.count]

        return HStack(spacing: 14) {
            // Left: Simulated Clean Multi-Format Super Reader + Floating Highlight Capsule
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Label(L10n.t("超级阅读器", "Super Reader"), systemImage: "doc.richtext")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(AexusTokens.secondaryInk)

                    Spacer()

                    HStack(spacing: 3) {
                        ForEach(Array(formats.enumerated()), id: \.offset) { idx, label in
                            let selected = idx == selectedReaderFormatIndex
                            Button {
                                withAnimation(AexusMotion.snappySpring) {
                                    selectedReaderFormatIndex = idx
                                }
                            } label: {
                                Text(label)
                                    .font(.system(size: 9.5, weight: selected ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(selected ? Color(hex: "#007AFF") : AexusTokens.tertiaryInk)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selected ? Color(hex: "#007AFF").opacity(0.14) : AexusTokens.subtleControlFill)
                                    )
                            }
                            .buttonStyle(.plain)
                            .aexusPointingHand()
                        }
                    }
                }

                Text(highlightedReaderExcerptAttributedString(tint: highlightColor))
                    .lineSpacing(3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(AexusTokens.elevatedCard)
                            .overlay(alignment: .leading) {
                                UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 9)
                                    .fill(highlightColor)
                                    .frame(width: 4)
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(
                                        isDemoJumpBackActive ? highlightColor.opacity(0.85) : Color.clear,
                                        lineWidth: isDemoJumpBackActive ? 1.5 : 0
                                    )
                            )
                    )

                // Mini Floating Annotation Capsule Demo
                HStack(spacing: 8) {
                    Text(L10n.t("点选高亮色：", "Highlight:"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AexusTokens.tertiaryInk)

                    ForEach(swatches, id: \.self) { hex in
                        let selected = activeHighlightHex == hex
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                activeHighlightHex = hex
                            }
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 15, height: 15)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? AexusTokens.primaryInk : Color.clear, lineWidth: 1.8)
                                )
                                .scaleEffect(selected ? 1.16 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .aexusPointingHand()
                    }
                    Spacer()
                    Text("P.14 · \(activeFormat)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)

            HairlineDivider(axis: .vertical)

            // Right: Live Synced Mind Map Excerpt Card with Click-to-Jump-Back Pulse
            Button {
                withAnimation(AexusMotion.snappySpring) {
                    isDemoJumpBackActive.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(L10n.t("摘录思维导图", "Mind Map Excerpt"), systemImage: "arrow.triangle.branch")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color(hex: "#007AFF"))
                        Spacer()
                        Text(isDemoJumpBackActive ? L10n.t("已回跳 P.14", "At P.14") : L10n.t("点按回跳原文", "Click to jump"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isDemoJumpBackActive ? Color(hex: "#34C759") : AexusTokens.tertiaryInk)
                    }

                    Spacer(minLength: 0)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(Color(hex: "#007AFF"))
                            Text(L10n.t("本地优先存储内核", "Local-First Engine"))
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }

                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(highlightColor)
                                .frame(width: 3)
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(L10n.t("SQLite WAL + FTS5 倒排索引", "SQLite WAL + FTS5 Full-Text Index"))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(AexusTokens.primaryInk)
                                    .multilineTextAlignment(.leading)
                                Text(L10n.t("摘自 \(activeFormat) · 第 14 页", "Excerpted from \(activeFormat) · Page 14"))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(AexusTokens.tertiaryInk)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(highlightColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.backward.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isDemoJumpBackActive ? Color(hex: "#34C759") : Color(hex: "#007AFF"))
                        Text(
                            isDemoJumpBackActive
                                ? L10n.t("已高亮定位左侧原文段落", "Highlighted source passage on the left")
                                : L10n.t("一键回跳至原文页码位置", "Jump back to exact source page")
                        )
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .padding(11)
                .frame(width: 245)
                .frame(maxHeight: .infinity)
                .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(highlightColor.opacity(0.45), lineWidth: 1.0)
                )
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 11))
            .aexusPointingHand()
        }
    }

    // Step 3 Interactive Sandbox: Unified Pad (Mind Map <-> Node Flow <-> Note Topology)
    private var stepThreeVisualCanvasSandbox: some View {
        VStack(spacing: 11) {
            HStack {
                HStack(spacing: 3) {
                    ForEach(StudioPreviewKind.allCases) { mode in
                        let selected = activeStudioPreviewTab == mode
                        Button {
                            withAnimation(AexusMotion.snappySpring) {
                                activeStudioPreviewTab = mode
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(mode.title)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(AexusTokens.elevatedCard)
                                        .shadow(color: Color.black.opacity(0.06), radius: 2, y: 1)
                                        .matchedGeometryEffect(id: "studio_preview_mode", in: previewCanvasNamespace)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .aexusPointingHand()
                    }
                }
                .padding(3)
                .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                Spacer()

                Text(L10n.t("点击上方胶囊实时预览 Pad 三大视图", "Click above to preview Pad's 3 modes"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AexusTokens.tertiaryInk)
            }

            ZStack {
                switch activeStudioPreviewTab {
                case .mindMap:
                    HStack(spacing: 18) {
                        miniCanvasPill(L10n.t("核心研究课题", "Research Hub"), hex: "#AF52DE", filled: true)
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color(hex: "#AF52DE"))
                        VStack(alignment: .leading, spacing: 6) {
                            miniCanvasPill(L10n.t("1. 文献综述与假设", "1. Literature & Hypothesis"), hex: "#007AFF", filled: false)
                            miniCanvasPill(L10n.t("2. 实验设计与指标", "2. Experiment & Metrics"), hex: "#34C759", filled: false)
                            miniCanvasPill(L10n.t("3. 架构演进路线", "3. Architecture Roadmap"), hex: "#FF9500", filled: false)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))

                case .nodeFlow:
                    HStack(spacing: 12) {
                        miniDiagramNode(title: "Client UI", badge: L10n.t("双击开笔记", "Open Note"), hex: "#007AFF")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                        miniDiagramNode(title: "Domain Store", badge: L10n.t("⌘[ 返回流图", "⌘[ Return"), hex: "#F08705")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                        miniDiagramNode(title: "SQLite WAL", badge: "FTS5", hex: "#34C759")
                    }
                    .padding(.horizontal, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))

                case .topology:
                    HStack(spacing: 14) {
                        miniTopologyNode(
                            title: L10n.t("核心架构笔记", "Core Architecture"),
                            linksLabel: L10n.t("3 条双向引用", "3 Backlinks"),
                            hex: "#AF52DE",
                            isHub: true
                        )
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color(hex: "#AF52DE"))
                        VStack(alignment: .leading, spacing: 6) {
                            miniCanvasPill(L10n.t("[[超级阅读器摘录]]", "[[Super Reader Excerpts]]"), hex: "#007AFF", filled: false)
                            miniCanvasPill(L10n.t("[[节点流图系统设计]]", "[[Node Flow Architecture]]"), hex: "#F08705", filled: false)
                            miniCanvasPill(L10n.t("[[季度研发里程碑]]", "[[Quarterly Milestones]]"), hex: "#34C759", filled: false)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(10)
            .background(AexusTokens.elevatedCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
        }
    }

    private func miniCanvasPill(_ text: String, hex: String, filled: Bool) -> some View {
        let c = Color(hex: hex)
        return Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(filled ? Color.white : AexusTokens.primaryInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(filled ? c : c.opacity(0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(c.opacity(0.42), lineWidth: filled ? 0 : 0.85)
            )
    }

    private func miniDiagramNode(title: String, badge: String, hex: String) -> some View {
        let c = Color(hex: hex)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Circle().fill(c).frame(width: 7, height: 7)
                Spacer()
                Text(badge)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(c)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(c.opacity(0.14), in: Capsule())
            }
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(AexusTokens.primaryInk)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(AexusTokens.sidebarSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(c.opacity(0.38), lineWidth: 0.9))
    }

    private func miniTopologyNode(title: String, linksLabel: String, hex: String, isHub: Bool) -> some View {
        let c = Color(hex: hex)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(c).frame(width: 7.5, height: 7.5)
                Text(linksLabel)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(c)
            }
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isHub ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(c.opacity(isHub ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.opacity(0.45), lineWidth: 0.9))
    }

    // MARK: - Slide Copy & Key Highlights

    private func copyAndHighlightsSection(cardWidth: CGFloat) -> some View {
        let slide = activeSlide

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(slide.badgeText)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(slideAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(slideAccent.opacity(0.13), in: Capsule())
                    .lineLimit(1)

                Spacer()

                // Prev / Next slide micro controls
                HStack(spacing: 6) {
                    let totalSlides = slides.count
                    if currentStepIndex < totalSlides - 1 {
                        Button {
                            withAnimation(AexusMotion.showcaseSpring) {
                                currentStepIndex += 1
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(L10n.t("下一步 (\(currentStepIndex + 2)/\(totalSlides))", "Next (\(currentStepIndex + 2)/\(totalSlides))"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(slideAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(slideAccent.opacity(isNextStepHovered ? 0.20 : 0.12))
                            )
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 12))
                        .aexusPointingHand()
                        .onHover { hovering in
                            withAnimation(AexusMotion.microHover) {
                                isNextStepHovered = hovering
                            }
                        }
                        .help(L10n.t("浏览下一张核心特性卡 (→ / Return)", "Next feature card (→ / Return)"))
                    }

                    OnboardingPagerArrowButton(
                        systemImage: "chevron.left",
                        isDisabled: currentStepIndex == 0
                    ) {
                        withAnimation(AexusMotion.showcaseSpring) {
                            currentStepIndex = max(0, currentStepIndex - 1)
                        }
                    }

                    OnboardingPagerArrowButton(
                        systemImage: "chevron.right",
                        isDisabled: currentStepIndex >= totalSlides - 1
                    ) {
                        withAnimation(AexusMotion.showcaseSpring) {
                            currentStepIndex = min(totalSlides - 1, currentStepIndex + 1)
                        }
                    }
                }
            }

            Text(slide.headline)
                .font(.system(size: cardWidth < 580 ? 18 : 20, weight: .bold))
                .foregroundStyle(AexusTokens.primaryInk)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(slide.description)
                .font(.system(size: 13))
                .foregroundStyle(AexusTokens.secondaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(slide.highlights.enumerated()), id: \.offset) { idx, item in
                        onboardingHighlightButton(idx: idx, item: item)
                    }
                }

                VStack(spacing: 7) {
                    ForEach(Array(slide.highlights.enumerated()), id: \.offset) { idx, item in
                        onboardingHighlightButton(idx: idx, item: item)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private func onboardingHighlightButton(
        idx: Int,
        item: (icon: String, label: String, kbd: String?)
    ) -> some View {
        let isHovered = hoveredHighlightIndex == idx
        return Button {
            triggerInteractiveDemoForHighlight(index: idx)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(slideAccent)
                Text(item.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AexusTokens.primaryInk)
                    .lineLimit(1)
                if let kbd = item.kbd {
                    AexusKbdBadge(kbd, fontSize: 10)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .fill(isHovered ? slideAccent.opacity(0.11) : AexusTokens.subtleControlFill.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                    .strokeBorder(isHovered ? slideAccent.opacity(0.36) : AexusTokens.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: AexusTokens.Radius.sm))
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                hoveredHighlightIndex = hovering ? idx : (hoveredHighlightIndex == idx ? nil : hoveredHighlightIndex)
            }
        }
    }

    // MARK: - Dual Action Footer

    private var bottomActionFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                shortcutFooterAccessory
                Spacer(minLength: 8)
                blankStartFooterButton
                showcaseStartFooterButton
            }

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    shortcutFooterAccessory
                    Spacer(minLength: 8)
                }
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    blankStartFooterButton
                    showcaseStartFooterButton
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(AexusTokens.sidebarSurface.opacity(0.75))
    }

    @ViewBuilder
    private var shortcutFooterAccessory: some View {
        if onOpenShortcutCheatSheet != nil || appState != nil {
            Button {
                completeAndClose(seedShowcase: false)
                if let onOpenShortcutCheatSheet {
                    onOpenShortcutCheatSheet()
                } else {
                    appState?.toggleShortcutCheatSheet()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 12, weight: .medium))
                    Text(L10n.t("快捷键速查", "Shortcuts"))
                        .font(.system(size: 12, weight: .medium))
                    AexusKbdBadge("⌘/", fontSize: 10)
                }
                .foregroundStyle(isShortcutLinkHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous)
                        .fill(isShortcutLinkHovered ? AexusTokens.hoverFill : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .aexusPointingHand()
            .onHover { hovering in
                withAnimation(AexusMotion.microHover) {
                    isShortcutLinkHovered = hovering
                }
            }
            .help(L10n.t("打开全局快捷键与效率速查面板 (⌘/)", "Open Keyboard Shortcuts (⌘/)"))
        } else {
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                Text(L10n.t("随时按", "Press"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                AexusKbdBadge("⌘/", fontSize: 10)
                Text(L10n.t("查看快捷键速查", "for shortcuts"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.tertiaryInk)
            }
        }
    }

    private var blankStartFooterButton: some View {
        OnboardingFooterButton(
            title: L10n.t("直接开始空白创作", "Start Blank"),
            systemImage: "square.and.pencil",
            isPrimary: false,
            accentColor: AppleNotesTheme.goldenYellow,
            accentHex: AppleNotesTheme.defaultAccentHex,
            tooltip: L10n.t("不加载额外示例，立即进入纯净空白笔记开始写作", "Skip sample data and start writing in a clean workspace")
        ) {
            completeAndClose(seedShowcase: false)
        }
    }

    private var showcaseStartFooterButton: some View {
        OnboardingFooterButton(
            title: L10n.t("开启全功能示例空间（推荐）", "Explore Sample Workspace"),
            systemImage: "sparkles",
            isPrimary: true,
            accentColor: AppleNotesTheme.goldenYellow,
            accentHex: AppleNotesTheme.defaultAccentHex,
            tooltip: L10n.t("一键预置精炼示例笔记、实时数学预算表、双链笔记拓扑与超级阅读器示例", "Preload sample notes, live math sheet, Note Topology, and Super Reader examples")
        ) {
            completeAndClose(seedShowcase: true)
        }
    }

    private func highlightedReaderExcerptAttributedString(tint: Color) -> AttributedString {
        var prefix = AttributedString(L10n.t("本地优先知识引擎通过 ", "The local-first knowledge engine pairs "))
        prefix.font = .system(size: 12.5)
        prefix.foregroundColor = AexusTokens.secondaryInk

        var marked = AttributedString(L10n.t(" SQLite WAL 并发日志与 FTS5 倒排索引 ", " SQLite WAL concurrency with FTS5 full-text search "))
        marked.font = .system(size: 12.5, weight: .semibold)
        marked.foregroundColor = AexusTokens.primaryInk
        marked.backgroundColor = tint.opacity(colorScheme == .dark ? 0.30 : 0.24)

        var suffix = AttributedString(L10n.t(" 实现亚毫秒级全文检索与顺滑阅读导图联动。", " for sub-millisecond recall and fluid Mind Map excerpts."))
        suffix.font = .system(size: 12.5)
        suffix.foregroundColor = AexusTokens.secondaryInk

        return prefix + marked + suffix
    }

    // MARK: - Actions & Workspace Provisioning

    private func completeAndClose(seedShowcase: Bool) {
        removeKeyboardNavigation()
        if seedShowcase {
            provisionSampleWorkspaceIfAvailable()
            onExploreSampleWorkspace?()
        } else {
            ensureBlankReadyIfAvailable()
            onStartBlankWorkspace?()
        }

        let finalize = {
            hasCompletedOnboarding = true
            observedSidebarStore.isOnboardingPresented = false
            externalIsPresented?.wrappedValue = false
            isDismissing = false
        }

        if reduceMotion {
            finalize()
        } else {
            withAnimation(AexusMotion.panelSpring) {
                isDismissing = true
                hasCompletedOnboarding = true
                observedSidebarStore.isOnboardingPresented = false
                externalIsPresented?.wrappedValue = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                isDismissing = false
            }
        }
    }

    private func provisionSampleWorkspaceIfAvailable() {
        guard let appState else { return }
        var welcomeId: UUID? = nil
        if let repository = appState.repository {
            welcomeId = try? SampleDataSeeder.seedShowcaseWorkspaceIfNeeded(repository: repository)
        }
        appState.studyStore.bootstrapIfNeeded()
        if appState.studyStore.documents.isEmpty {
            _ = appState.studyStore.createSampleStudyDocument()
        }
        appState.blockWorkspaceStore.bootstrapIfNeeded()
        appState.mindMapStore.bootstrapIfNeeded()
        if appState.mindMapStore.documents.isEmpty {
            _ = appState.mindMapStore.createFromTemplate(.swotAnalysis)
        }
        appState.drawioStore.bootstrapIfNeeded()

        appState.reloadAll()
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.centerMode = .noteEditor

        if let welcomeId {
            appState.navigateToNote(id: welcomeId)
        } else if let existingWelcome = appState.activeNoteSummaries.first(where: { ($0.title.contains("Welcome to Aexus-Note") || $0.title.contains("Welcome to Aexus Notes")) && !$0.isDeleted }) {
            appState.navigateToNote(id: existingWelcome.id)
        } else if let first = appState.activeNoteSummaries.first(where: { !$0.isDeleted }) {
            appState.navigateToNote(id: first.id)
        }
        appState.showToast(L10n.t("已开启全功能示例空间", "Sample Workspace Ready"), icon: "sparkles")
    }

    private func ensureBlankReadyIfAvailable() {
        guard let appState else { return }
        if appState.activeNoteSummaries.filter({ !$0.isDeleted }).isEmpty {
            _ = appState.createNewNote()
        }
    }

    private func triggerInteractiveDemoForHighlight(index: Int) {
        withAnimation(AexusMotion.snappySpring) {
            switch currentStepIndex {
            case 0:
                selectedMathPresetIndex = (selectedMathPresetIndex + 1) % 3
            case 1:
                if index == 0 {
                    selectedReaderFormatIndex = (selectedReaderFormatIndex + 1) % 4
                } else if index == 2 {
                    isDemoJumpBackActive.toggle()
                } else {
                    let order = ["#FFD60A", "#34C759", "#007AFF", "#AF52DE", "#FF9500"]
                    let nextIdx = ((order.firstIndex(of: activeHighlightHex) ?? 0) + 1) % order.count
                    activeHighlightHex = order[nextIdx]
                }
            default:
                let tabs = StudioPreviewKind.allCases
                if index < tabs.count {
                    activeStudioPreviewTab = tabs[index]
                }
            }
        }
    }

    // MARK: - Keyboard Arrow, Return & Escape Navigation

    private func installKeyboardNavigation() {
        removeKeyboardNavigation()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard shouldShowOverlay else { return event }
            let slideCount = slides.count
            switch event.keyCode {
            case 53: // Escape
                completeAndClose(seedShowcase: false)
                return nil
            case 36, 76: // Return / Enter
                if currentStepIndex < slideCount - 1 {
                    withAnimation(AexusMotion.showcaseSpring) {
                        currentStepIndex += 1
                    }
                } else {
                    completeAndClose(seedShowcase: true)
                }
                return nil
            case 123: // Left arrow
                if currentStepIndex > 0 {
                    withAnimation(AexusMotion.showcaseSpring) {
                        currentStepIndex -= 1
                    }
                    return nil
                }
            case 124: // Right arrow
                if currentStepIndex < slideCount - 1 {
                    withAnimation(AexusMotion.showcaseSpring) {
                        currentStepIndex += 1
                    }
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    private func removeKeyboardNavigation() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Tactile Pager & Footer Buttons

private struct OnboardingPagerArrowButton: View {
    let systemImage: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isDisabled ? AexusTokens.tertiaryInk : AexusTokens.primaryInk)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(isHovered && !isDisabled ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.42 : 1.0)
        .aexusPointingHand(!isDisabled)
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
    }
}

private struct OnboardingFooterButton: View {
    let title: String
    let systemImage: String
    let isPrimary: Bool
    let accentColor: Color
    let accentHex: String
    let tooltip: String
    let action: () -> Void

    @State private var isHovered: Bool = false

    private var foreground: Color {
        if isPrimary {
            return AppleNotesTheme.contrastingForeground(forAccentHex: accentHex)
        }
        return isHovered ? AexusTokens.primaryInk : AexusTokens.secondaryInk
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, isPrimary ? 16 : 14)
            .padding(.vertical, 8.5)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .fill(
                        isPrimary
                            ? accentColor.opacity(isHovered ? 0.90 : 1.0)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.subtleControlFill)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                    .strokeBorder(
                        isPrimary
                            ? accentColor.opacity(0.38)
                            : (isHovered ? AexusTokens.glassBorder : AexusTokens.hairline),
                        lineWidth: 0.85
                    )
            )
            .shadow(
                color: isPrimary ? accentColor.opacity(isHovered ? 0.30 : 0.18) : Color.clear,
                radius: isHovered ? 11 : 6,
                x: 0,
                y: 3
            )
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.975, cornerRadius: AexusTokens.Radius.md))
        .aexusPointingHand()
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovered = hovering
            }
        }
        .help(tooltip)
    }
}
