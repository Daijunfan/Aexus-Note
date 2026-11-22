import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Xmind Pro Pitch Mode (演说模式 — Automatic Kinetic Presentation Deck)

/// Curated Xmind Pro Pitch Mode presentation visual themes.
public enum XmindPitchTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case midnightCinema
    case editorialPaper
    case auroraGradient
    case emeraldExecutive
    case minimalSwiss

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .midnightCinema: return "Midnight"
        case .editorialPaper: return "Editorial"
        case .auroraGradient: return "Aurora"
        case .emeraldExecutive: return "Executive"
        case .minimalSwiss: return "Swiss"
        }
    }

    public var isDark: Bool {
        switch self {
        case .editorialPaper, .minimalSwiss: return false
        default: return true
        }
    }

    public var bgStartHex: String {
        switch self {
        case .midnightCinema: return "#0B1120"
        case .editorialPaper: return "#FAF6EE"
        case .auroraGradient: return "#140F2D"
        case .emeraldExecutive: return "#091D1A"
        case .minimalSwiss: return "#FFFFFF"
        }
    }

    public var bgEndHex: String {
        switch self {
        case .midnightCinema: return "#172554"
        case .editorialPaper: return "#F1E9DC"
        case .auroraGradient: return "#2E1065"
        case .emeraldExecutive: return "#113832"
        case .minimalSwiss: return "#F3F4F6"
        }
    }
}

/// Single compiled slide inside an Xmind Pitch Mode deck.
public struct XmindPitchSlide: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case title
        case branchOverview
        case topicDetail
        case closing
    }

    public struct BulletItem: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let title: String
        public let numberPrefix: String?
        public let snippet: String
        public let marker: XmindTopicMarker?
        public let labels: [String]
        public let equation: String?
        public let childCount: Int
    }

    public let id: String
    public let kind: Kind
    public let focusNodeId: UUID?
    public let breadcrumb: [String]
    public let numberPrefix: String?
    public let title: String
    public let subtitle: String
    public let accentHex: String
    public let marker: XmindTopicMarker?
    public let labels: [String]
    public let equation: String?
    public let calloutText: String?
    public let summaryTitle: String?
    public let bullets: [BulletItem]
}

/// Pure, unit-testable compiler transforming any live `KnowledgeGraph` + `XmindNodeStyleStore` annotations
/// into a cohesive, story-driven Xmind Pro Pitch presentation deck.
public enum XmindPitchDeckCompiler {
    @MainActor
    public static func compile(
        graph: KnowledgeGraph,
        styleStore: XmindNodeStyleStore,
        theme: XmindColorTheme,
        branchColorMode: XmindBranchColorMode,
        numberingStyle: XmindNumberingStyle = .decimal
    ) -> [XmindPitchSlide] {
        compile(
            graph: graph,
            customOrder: styleStore.siblingOrderByNodeId,
            customColorByNodeId: styleStore.customColorByNodeId,
            markerByNodeId: styleStore.markerByNodeId,
            labelsByNodeId: styleStore.labelsByNodeId,
            equationByNodeId: styleStore.equationByNodeId,
            callouts: styleStore.callouts,
            summaries: styleStore.summaries,
            tasks: styleStore.taskByNodeId,
            theme: theme,
            branchColorMode: branchColorMode,
            numberingStyle: numberingStyle
        )
    }

    public static func compile(
        graph: KnowledgeGraph,
        customOrder: [UUID: Int] = [:],
        customColorByNodeId: [UUID: String] = [:],
        markerByNodeId: [UUID: XmindTopicMarker] = [:],
        labelsByNodeId: [UUID: [String]] = [:],
        equationByNodeId: [UUID: String] = [:],
        callouts: [XmindCallout] = [],
        summaries: [XmindSummary] = [],
        tasks: [UUID: XmindTaskInfo] = [:],
        theme: XmindColorTheme = .rainbow,
        branchColorMode: XmindBranchColorMode = .rainbow,
        numberingStyle: XmindNumberingStyle = .decimal
    ) -> [XmindPitchSlide] {
        guard !graph.nodes.isEmpty else { return [] }
        let nodeById = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        let numbers = XmindNumberingEngine.computeNumbers(in: graph, style: numberingStyle, customOrder: customOrder)
        let calloutByNode = Dictionary(uniqueKeysWithValues: callouts.map { ($0.nodeId, $0.text) })
        let summaryByParent = Dictionary(uniqueKeysWithValues: summaries.map { ($0.parentNodeId, $0.title) })

        var outMap: [UUID: [UUID]] = [:]
        var inCount: [UUID: Int] = [:]
        var connected = Set<UUID>()
        for edge in graph.edges where edge.kind == .explicitLink && edge.sourceId != edge.targetId {
            outMap[edge.sourceId, default: []].append(edge.targetId)
            inCount[edge.targetId, default: 0] += 1
            connected.insert(edge.sourceId)
            connected.insert(edge.targetId)
        }
        for key in outMap.keys {
            outMap[key]?.sort { lhs, rhs in
                if let lOrd = customOrder[lhs], let rOrd = customOrder[rhs], lOrd != rOrd {
                    return lOrd < rOrd
                }
                return (nodeById[lhs]?.displayTitle ?? "").localizedCaseInsensitiveCompare(nodeById[rhs]?.displayTitle ?? "") == .orderedAscending
            }
        }

        func accentHex(for node: GraphNode) -> String {
            if let c = customColorByNodeId[node.id] { return c }
            switch branchColorMode {
            case .rainbow:
                return (node.layerIndex == 0 && node.outDegree > 0) ? theme.centralTopicHex : theme.branchColorHex(at: node.branchColorIndex)
            case .folder:
                return node.folderColorHex
            case .monochrome:
                return theme.isDark ? "#94A3B8" : "#334155"
            }
        }

        var roots = graph.nodes
            .filter { connected.contains($0.id) && inCount[$0.id, default: 0] == 0 }
            .sorted { lhs, rhs in
                if lhs.outDegree != rhs.outDegree { return lhs.outDegree > rhs.outDegree }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
            .map(\.id)
        if roots.isEmpty, let first = graph.nodes.first?.id {
            roots = [first]
        }

        var slides: [XmindPitchSlide] = []
        var visited = Set<UUID>()

        func makeBullet(for id: UUID) -> XmindPitchSlide.BulletItem? {
            guard let n = nodeById[id] else { return nil }
            let eq = equationByNodeId[id].map { XmindLaTeXFormatter.prettyMath($0) }
            return XmindPitchSlide.BulletItem(
                id: id,
                title: n.displayTitle,
                numberPrefix: numbers[id],
                snippet: n.isLocked ? "" : n.snippet,
                marker: markerByNodeId[id],
                labels: labelsByNodeId[id] ?? [],
                equation: eq,
                childCount: (outMap[id] ?? []).count
            )
        }

        if let primaryRootId = roots.first, let rootNode = nodeById[primaryRootId] {
            visited.insert(primaryRootId)
            let directKids = (outMap[primaryRootId] ?? []).filter { nodeById[$0] != nil && !visited.contains($0) }
            let rootEq = equationByNodeId[primaryRootId].map { XmindLaTeXFormatter.prettyMath($0) }

            // 1. Opening Title Slide
            slides.append(
                XmindPitchSlide(
                    id: "title-\(primaryRootId.uuidString)",
                    kind: .title,
                    focusNodeId: primaryRootId,
                    breadcrumb: [],
                    numberPrefix: nil,
                    title: rootNode.displayTitle,
                    subtitle: rootNode.isLocked ? "" : rootNode.snippet,
                    accentHex: theme.branchColorHex(at: 0),
                    marker: markerByNodeId[primaryRootId],
                    labels: labelsByNodeId[primaryRootId] ?? [],
                    equation: rootEq,
                    calloutText: calloutByNode[primaryRootId],
                    summaryTitle: summaryByParent[primaryRootId],
                    bullets: directKids.compactMap(makeBullet)
                )
            )

            // 2. Recursive Branch & Subtopic Slides
            func emitBranchSlides(_ nodeId: UUID, breadcrumb: [String], depth: Int) {
                guard visited.insert(nodeId).inserted, let node = nodeById[nodeId] else { return }
                let kids = (outMap[nodeId] ?? []).filter { nodeById[$0] != nil && !visited.contains($0) }
                let eq = equationByNodeId[nodeId].map { XmindLaTeXFormatter.prettyMath($0) }
                let hasRichContent = !kids.isEmpty
                    || (!node.isLocked && !node.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    || eq != nil
                    || calloutByNode[nodeId] != nil
                    || depth == 1

                if hasRichContent {
                    slides.append(
                        XmindPitchSlide(
                            id: "slide-\(nodeId.uuidString)",
                            kind: depth == 1 ? .branchOverview : .topicDetail,
                            focusNodeId: nodeId,
                            breadcrumb: breadcrumb,
                            numberPrefix: numbers[nodeId],
                            title: node.displayTitle,
                            subtitle: node.isLocked ? "" : node.snippet,
                            accentHex: accentHex(for: node),
                            marker: markerByNodeId[nodeId],
                            labels: labelsByNodeId[nodeId] ?? [],
                            equation: eq,
                            calloutText: calloutByNode[nodeId],
                            summaryTitle: summaryByParent[nodeId],
                            bullets: kids.compactMap(makeBullet)
                        )
                    )
                }

                for kidId in kids {
                    let grandKids = (outMap[kidId] ?? []).filter { !visited.contains($0) }
                    let kidNode = nodeById[kidId]
                    let kidHasDetail = !grandKids.isEmpty
                        || (!(kidNode?.isLocked ?? true) && !(kidNode?.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))
                        || equationByNodeId[kidId] != nil
                        || calloutByNode[kidId] != nil
                    if kidHasDetail {
                        emitBranchSlides(kidId, breadcrumb: breadcrumb + [node.displayTitle], depth: depth + 1)
                    } else {
                        visited.insert(kidId)
                    }
                }
            }

            for kidId in directKids {
                emitBranchSlides(kidId, breadcrumb: [rootNode.displayTitle], depth: 1)
            }
        }

        // 3. Closing Wrap-Up Slide with Live Map Metrics
        let scheduledTasks = Array(tasks.values)
        let avgCompletion: Int = scheduledTasks.isEmpty
            ? 0
            : Int((Double(scheduledTasks.reduce(0) { $0 + $1.progress }) / Double(scheduledTasks.count)).rounded())
        let closingSubtitle = scheduledTasks.isEmpty
            ? "\(graph.nodes.count) Topics · \(graph.edges.count) Connections · \(summaries.count) Summaries"
            : "\(graph.nodes.count) Topics · \(scheduledTasks.count) Scheduled Tasks (\(avgCompletion)% Complete)"
        slides.append(
            XmindPitchSlide(
                id: "closing-summary",
                kind: .closing,
                focusNodeId: roots.first,
                breadcrumb: ["Wrap-Up"],
                numberPrefix: nil,
                title: "Key Takeaways",
                subtitle: closingSubtitle,
                accentHex: theme.branchColorHex(at: 2),
                marker: .check,
                labels: Array(Set(labelsByNodeId.values.flatMap { $0 })).sorted().prefix(5).map { $0 },
                equation: nil,
                calloutText: nil,
                summaryTitle: summaries.first?.title,
                bullets: summaries.prefix(4).compactMap { sum in
                    guard let parent = nodeById[sum.parentNodeId] else { return nil }
                    return XmindPitchSlide.BulletItem(
                        id: sum.id,
                        title: sum.title,
                        numberPrefix: nil,
                        snippet: parent.displayTitle,
                        marker: .star,
                        labels: [],
                        equation: nil,
                        childCount: 0
                    )
                }
            )
        )

        return slides
    }
}

/// Authentic Xmind Pro Full-Canvas Pitch Mode Presenter Overlay (in-canvas, zero external windows!).
struct XmindPitchModeView: View {
    let graph: KnowledgeGraph
    let routedEdges: [RoutedDiagramEdge]
    let theme: XmindColorTheme
    let branchColorMode: XmindBranchColorMode
    let fontFamily: XmindFontFamily
    let numberingStyle: XmindNumberingStyle
    @ObservedObject var styleStore: XmindNodeStyleStore
    let onOpenNote: (UUID) -> Void
    let onDismiss: () -> Void

    @AppStorage("aexus.xmindPitchTheme") private var pitchThemeRaw: String = XmindPitchTheme.midnightCinema.rawValue
    @State private var currentIndex: Int = 0
    @State private var revealedBullets: Int = 1
    @State private var showSlideStrip: Bool = false
    @State private var showMapPeek: Bool = false
    @State private var laserMode: Bool = false
    @State private var laserLocation: CGPoint? = nil
    @State private var elapsedSeconds: Int = 0
    @State private var keyMonitor: Any? = nil

    private var pitchTheme: XmindPitchTheme {
        XmindPitchTheme(rawValue: pitchThemeRaw) ?? .midnightCinema
    }

    private var slides: [XmindPitchSlide] {
        XmindPitchDeckCompiler.compile(
            graph: graph,
            styleStore: styleStore,
            theme: theme,
            branchColorMode: branchColorMode,
            numberingStyle: numberingStyle
        )
    }

    private var currentSlide: XmindPitchSlide? {
        let deck = slides
        guard !deck.isEmpty else { return nil }
        return deck[min(max(0, currentIndex), deck.count - 1)]
    }

    private var primaryTextColor: Color {
        pitchTheme.isDark ? Color(red: 0.96, green: 0.98, blue: 1.0) : Color(red: 0.08, green: 0.10, blue: 0.16)
    }

    private var secondaryTextColor: Color {
        pitchTheme.isDark ? Color.white.opacity(0.66) : Color.black.opacity(0.56)
    }

    private var cardSurfaceColor: Color {
        pitchTheme.isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.88)
    }

    private var timerString: String {
        String(format: "%02d:%02d", elapsedSeconds / 60, elapsedSeconds % 60)
    }

    var body: some View {
        let deck = slides
        let slide = currentSlide
        let accent = GraphTheme.swiftUIColor(hex: slide?.accentHex ?? theme.branchColorHex(at: 0))

        ZStack {
            // 1. Rich Kinetic Gradient Backdrop
            LinearGradient(
                colors: [
                    GraphTheme.swiftUIColor(hex: pitchTheme.bgStartHex),
                    GraphTheme.swiftUIColor(hex: pitchTheme.bgEndHex)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            // Ambient radial glow synced to active branch color!
            RadialGradient(
                colors: [accent.opacity(pitchTheme.isDark ? 0.24 : 0.12), Color.clear],
                center: .topTrailing,
                startRadius: 40,
                endRadius: 640
            )
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.5), value: currentIndex)

            VStack(spacing: 0) {
                // Top Presenter Bar
                presenterTopBar(deckCount: deck.count, accent: accent)

                // Active Slide Stage + Optional Map Overview Peek Split
                HStack(spacing: 0) {
                    if let slide {
                        slideStage(slide: slide, accent: accent)
                            .id(slide.id)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.965)).combined(with: .offset(x: 24)),
                                removal: .opacity.combined(with: .scale(scale: 1.02)).combined(with: .offset(x: -18))
                            ))
                            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: slide.id)
                    }

                    if showMapPeek {
                        mapOverviewPeekPane(focusNodeId: slide?.focusNodeId, accent: accent)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Optional Slide Thumbnail Strip (Toggle with `O`)
                if showSlideStrip {
                    slideStripBar(deck: deck)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // Bottom Progress Bar + Controls
                presenterBottomBar(deckCount: deck.count, accent: accent)
            }

            // Optional Laser Pointer Spotlight
            if laserMode, let pt = laserLocation {
                Circle()
                    .fill(RadialGradient(colors: [Color.red, Color.red.opacity(0.35), Color.clear], center: .center, startRadius: 2, endRadius: 16))
                    .frame(width: 32, height: 32)
                    .position(pt)
                    .allowsHitTesting(false)
            }
        }
        .onContinuousHover { phase in
            if laserMode {
                switch phase {
                case .active(let loc): laserLocation = loc
                case .ended: laserLocation = nil
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                elapsedSeconds += 1
            }
        }
        .onAppear {
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private func presenterTopBar(deckCount: Int, accent: Color) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)
                Text("PITCH MODE")
                    .font(.system(size: 10.5, weight: .bold, design: fontFamily.swiftUIDesign))
                    .tracking(1.1)
                    .foregroundStyle(secondaryTextColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(cardSurfaceColor))

            Text(timerString)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(secondaryTextColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(cardSurfaceColor))

            Spacer()

            // Pitch Theme Picker Pills
            HStack(spacing: 4) {
                ForEach(XmindPitchTheme.allCases) { t in
                    let active = t == pitchTheme
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            pitchThemeRaw = t.rawValue
                        }
                    } label: {
                        Text(t.displayName)
                            .font(.system(size: 10.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? primaryTextColor : secondaryTextColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(active ? accent.opacity(0.28) : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(cardSurfaceColor))

            // Map Overview Peek (M)
            Button {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                    showMapPeek.toggle()
                }
            } label: {
                Label("Map", systemImage: "map")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(showMapPeek ? .white : primaryTextColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(showMapPeek ? accent : cardSurfaceColor))
            }
            .buttonStyle(.plain)
            .help("Toggle Live Mind Map Peek (M)")

            // Laser Pointer Toggle (L)
            Button {
                laserMode.toggle()
                if !laserMode { laserLocation = nil }
            } label: {
                Image(systemName: "laser.burst")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(laserMode ? .white : primaryTextColor)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(laserMode ? Color.red : cardSurfaceColor))
            }
            .buttonStyle(.plain)
            .help("Laser Pointer (L)")

            // Slide Overview Strip (O)
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    showSlideStrip.toggle()
                }
            } label: {
                Image(systemName: "square.grid.3x1.below.line.grid.1x2")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(showSlideStrip ? .white : primaryTextColor)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(showSlideStrip ? accent : cardSurfaceColor))
            }
            .buttonStyle(.plain)
            .help("Slide Strip (O)")

            // Exit Pitch Mode (Esc)
            Button(action: onDismiss) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                    Text("Exit")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(primaryTextColor)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(cardSurfaceColor))
            }
            .buttonStyle(.plain)
            .help("Exit Pitch Mode (Esc)")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private func slideStage(slide: XmindPitchSlide, accent: Color) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: slide.kind == .title || slide.kind == .closing ? .center : .leading, spacing: 22) {
                // Breadcrumb trail
                if !slide.breadcrumb.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(slide.breadcrumb.enumerated()), id: \.offset) { idx, crumb in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(secondaryTextColor.opacity(0.6))
                            }
                            Text(crumb)
                                .font(.system(size: 12.5, weight: .semibold, design: fontFamily.swiftUIDesign))
                                .foregroundStyle(accent)
                        }
                    }
                }

                // Title Hero Row
                HStack(spacing: 12) {
                    if let num = slide.numberPrefix, !num.isEmpty {
                        Text(num)
                            .font(.system(size: slide.kind == .title ? 28 : 24, weight: .heavy, design: .rounded))
                            .foregroundStyle(accent)
                    }
                    if let marker = slide.marker {
                        Image(systemName: marker.systemImage)
                            .font(.system(size: slide.kind == .title ? 30 : 24, weight: .bold))
                            .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
                    }
                    Text(slide.title)
                        .font(.system(size: slide.kind == .title ? 46 : 36, weight: .bold, design: fontFamily.swiftUIDesign))
                        .foregroundStyle(primaryTextColor)
                        .multilineTextAlignment(slide.kind == .title || slide.kind == .closing ? .center : .leading)
                }

                // Subtitle / Note Excerpt
                if !slide.subtitle.isEmpty {
                    Text(slide.subtitle)
                        .font(.system(size: 17, weight: .regular, design: fontFamily.swiftUIDesign))
                        .foregroundStyle(secondaryTextColor)
                        .multilineTextAlignment(slide.kind == .title || slide.kind == .closing ? .center : .leading)
                        .frame(maxWidth: 740, alignment: slide.kind == .title || slide.kind == .closing ? .center : .leading)
                }

                // Labels + Equation + Callout Badges
                if !slide.labels.isEmpty || slide.equation != nil || slide.calloutText != nil {
                    HStack(spacing: 10) {
                        ForEach(slide.labels, id: \.self) { label in
                            Text("#\(label)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(accent.opacity(0.16)))
                        }
                        if let eq = slide.equation, !eq.isEmpty {
                            Text(eq)
                                .font(.system(size: 15, weight: .semibold, design: .serif))
                                .foregroundStyle(primaryTextColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(cardSurfaceColor))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1))
                        }
                        if let callout = slide.calloutText, !callout.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "bubble.left.fill")
                                    .font(.system(size: 11))
                                Text(callout)
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(Color(red: 0.96, green: 0.62, blue: 0.04))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                        }
                    }
                }

                // Progressive Kinetic Bullet Grid / List
                if !slide.bullets.isEmpty {
                    let columns = slide.kind == .title
                        ? [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 14)]
                        : [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach(Array(slide.bullets.enumerated()), id: \.element.id) { idx, bullet in
                            let visible = slide.kind == .title || slide.kind == .closing || idx < revealedBullets
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(accent)
                                        .frame(width: 4, height: 18)
                                    if let num = bullet.numberPrefix, !num.isEmpty {
                                        Text(num)
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(accent)
                                    }
                                    if let marker = bullet.marker {
                                        Image(systemName: marker.systemImage)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(GraphTheme.swiftUIColor(hex: marker.colorHex))
                                    }
                                    Text(bullet.title)
                                        .font(.system(size: 16.5, weight: .semibold, design: fontFamily.swiftUIDesign))
                                        .foregroundStyle(primaryTextColor)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                    if bullet.childCount > 0 {
                                        Text("+\(bullet.childCount)")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(accent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(accent.opacity(0.15)))
                                    }
                                }
                                if !bullet.snippet.isEmpty {
                                    Text(bullet.snippet)
                                        .font(.system(size: 13, design: fontFamily.swiftUIDesign))
                                        .foregroundStyle(secondaryTextColor)
                                        .lineLimit(3)
                                }
                                if let eq = bullet.equation, !eq.isEmpty {
                                    Text(eq)
                                        .font(.system(size: 13, weight: .medium, design: .serif))
                                        .foregroundStyle(accent)
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardSurfaceColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(accent.opacity(visible ? 0.34 : 0.08), lineWidth: 1)
                            )
                            .opacity(visible ? 1.0 : 0.16)
                            .scaleEffect(visible ? 1.0 : 0.96)
                            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: revealedBullets)
                        }
                    }
                    .frame(maxWidth: 920)
                }

                // Summary Takeaway Banner
                if let summary = slide.summaryTitle, !summary.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "curlybraces")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(accent)
                        Text("Summary: \(summary)")
                            .font(.system(size: 14, weight: .semibold, design: fontFamily.swiftUIDesign))
                            .foregroundStyle(primaryTextColor)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1))
                }
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity, minHeight: 420, alignment: slide.kind == .title || slide.kind == .closing ? .center : .topLeading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            advancePresentation()
        }
    }

    private func mapOverviewPeekPane(focusNodeId: UUID?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LIVE MAP CONTEXT")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(secondaryTextColor)
                Spacer()
                if let focusId = focusNodeId {
                    Button("Open Note") {
                        onDismiss()
                        onOpenNote(focusId)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                }
            }
            Canvas(opaque: false, rendersAsynchronously: false) { context, size in
                guard !graph.nodes.isEmpty else { return }
                let xs = graph.nodes.map(\.position.x)
                let ys = graph.nodes.map(\.position.y)
                let minX = (xs.min() ?? 0) - 90
                let maxX = (xs.max() ?? 100) + 90
                let minY = (ys.min() ?? 0) - 60
                let maxY = (ys.max() ?? 100) + 60
                let spanW = max(1, maxX - minX)
                let spanH = max(1, maxY - minY)
                let scale = min((size.width - 16) / spanW, (size.height - 16) / spanH)
                let ox = (size.width - spanW * scale) * 0.5 - minX * scale
                let oy = (size.height - spanH * scale) * 0.5 - minY * scale
                func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + ox, y: p.y * scale + oy) }

                for e in routedEdges {
                    var path = Path()
                    path.move(to: pt(e.sourcePort))
                    path.addLine(to: pt(e.targetPort))
                    context.stroke(path, with: .color(secondaryTextColor.opacity(0.32)), lineWidth: 1.0)
                }
                for n in graph.nodes {
                    let isFocused = n.id == focusNodeId
                    let p = pt(n.position)
                    let r = CGRect(x: p.x - (isFocused ? 14 : 9), y: p.y - (isFocused ? 5.5 : 3.5), width: isFocused ? 28 : 18, height: isFocused ? 11 : 7)
                    if isFocused {
                        let glow = CGRect(x: p.x - 19, y: p.y - 10, width: 38, height: 20)
                        context.fill(Path(roundedRect: glow, cornerRadius: 8), with: .color(accent.opacity(0.32)))
                    }
                    context.fill(Path(roundedRect: r, cornerRadius: 3.5), with: .color(isFocused ? accent : secondaryTextColor.opacity(0.45)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardSurfaceColor))
        }
        .padding(16)
        .frame(width: 280)
        .background(Color.black.opacity(pitchTheme.isDark ? 0.22 : 0.05))
    }

    private func slideStripBar(deck: [XmindPitchSlide]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(deck.enumerated()), id: \.element.id) { idx, s in
                    let active = idx == currentIndex
                    Button {
                        jumpToSlide(idx)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(idx + 1). \(s.kind == .title ? "Cover" : (s.kind == .closing ? "Summary" : "Slide"))")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(GraphTheme.swiftUIColor(hex: s.accentHex))
                            Text(s.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(primaryTextColor)
                                .lineLimit(2)
                        }
                        .padding(9)
                        .frame(width: 132, height: 56, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(cardSurfaceColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(active ? GraphTheme.swiftUIColor(hex: s.accentHex) : Color.clear, lineWidth: 1.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
    }

    private func presenterBottomBar(deckCount: Int, accent: Color) -> some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let progress = deckCount > 1 ? CGFloat(currentIndex) / CGFloat(deckCount - 1) : 1.0
                ZStack(alignment: .leading) {
                    Capsule().fill(secondaryTextColor.opacity(0.18))
                    Capsule().fill(accent).frame(width: max(12, geo.size.width * progress))
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: currentIndex)
            }
            .frame(height: 3.5)
            .padding(.horizontal, 24)

            HStack {
                Text("Space / → Next · ← Back · M Map · O Slides · Esc Exit")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryTextColor.opacity(0.8))

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        goPreviousSlide()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(primaryTextColor)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(cardSurfaceColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(currentIndex <= 0)
                    .opacity(currentIndex <= 0 ? 0.35 : 1.0)

                    Text("\(min(currentIndex + 1, max(1, deckCount))) / \(max(1, deckCount))")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(primaryTextColor)

                    Button {
                        advancePresentation()
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(accent))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    private func advancePresentation() {
        let deck = slides
        guard !deck.isEmpty else { return }
        if let slide = currentSlide,
           slide.kind != .title && slide.kind != .closing,
           revealedBullets < slide.bullets.count {
            revealedBullets += 1
            return
        }
        if currentIndex < deck.count - 1 {
            currentIndex += 1
            revealedBullets = 1
        }
    }

    private func goPreviousSlide() {
        guard currentIndex > 0 else { return }
        currentIndex -= 1
        revealedBullets = max(1, currentSlide?.bullets.count ?? 1)
    }

    private func jumpToSlide(_ idx: Int) {
        let deck = slides
        guard idx >= 0 && idx < deck.count else { return }
        currentIndex = idx
        revealedBullets = max(1, deck[idx].bullets.count)
    }

    private func installKeyMonitor() {
        #if canImport(AppKit)
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: // Escape
                onDismiss()
                return nil
            case 49, 124, 125, 36: // Space, Right, Down, Return
                advancePresentation()
                return nil
            case 123, 126: // Left, Up
                goPreviousSlide()
                return nil
            default:
                let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
                if ch == "m" {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) { showMapPeek.toggle() }
                    return nil
                } else if ch == "o" {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { showSlideStrip.toggle() }
                    return nil
                } else if ch == "l" {
                    laserMode.toggle()
                    return nil
                }
                return event
            }
        }
        #endif
    }

    private func removeKeyMonitor() {
        #if canImport(AppKit)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        #endif
    }
}
