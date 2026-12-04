import Foundation
import SwiftUI
import AexusCore

// MARK: - Floating Right-Margin Document Outline Rail (Ported from Aexus-Bot `DocumentOutlineRail.tsx`)

/// Notion-style floating outline rail displaying minimal horizontal heading ticks on the right edge,
/// expanding smoothly on hover or pin into an interactive H1/H2/H3 Table of Contents & reading stats card.
public struct BlockPageOutlineRail: View {
    public let headings: [BlockHeadingOutlineItem]
    public let stats: BlockPageStats
    public var activeHeadingId: UUID?
    @Binding public var isPinnedOpen: Bool
    public var accentColor: Color
    public let onSelectHeading: (UUID) -> Void

    @State private var isHovered: Bool = false
    @State private var hoveredHeadingId: UUID? = nil
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    public init(
        headings: [BlockHeadingOutlineItem],
        stats: BlockPageStats,
        activeHeadingId: UUID? = nil,
        isPinnedOpen: Binding<Bool>,
        accentColor: Color = Color(wsHex: "#E5A900"),
        onSelectHeading: @escaping (UUID) -> Void
    ) {
        self.headings = headings
        self.stats = stats
        self.activeHeadingId = activeHeadingId
        self._isPinnedOpen = isPinnedOpen
        self.accentColor = accentColor
        self.onSelectHeading = onSelectHeading
    }

    private var isExpanded: Bool {
        isPinnedOpen || isHovered
    }

    public var body: some View {
        let _ = l10n.language
        if !headings.isEmpty {
            ZStack(alignment: .topTrailing) {
                if isExpanded {
                    expandedPopoverCard
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                } else {
                    collapsedTicksRail
                        .transition(.opacity)
                }
            }
            .onHover { hovering in
                withAnimation(AexusMotion.snappySpring) {
                    isHovered = hovering
                }
            }
        }
    }

    private var collapsedTicksRail: some View {
        VStack(alignment: .trailing, spacing: 7) {
            ForEach(headings) { item in
                let isActive = (activeHeadingId == item.id) || (activeHeadingId == nil && item.id == headings.first?.id)
                let tickWidth: CGFloat = item.level == 1 ? 18 : (item.level == 2 ? 13 : 9)
                Capsule()
                    .fill(isActive ? accentColor : Color.secondary.opacity(0.38))
                    .frame(width: tickWidth, height: isActive ? 2.5 : 2)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .aexusPointingHand()
    }

    private var expandedPopoverCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(L10n.t("目录大纲", "Outline"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        isPinnedOpen.toggle()
                    }
                } label: {
                    Image(systemName: isPinnedOpen ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPinnedOpen ? accentColor : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            isPinnedOpen ? accentColor.opacity(0.15) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 6, showHoverBackground: !isPinnedOpen))
                .aexusPointingHand()
                .help(isPinnedOpen ? L10n.t("取消固定大纲", "Unpin Outline") : L10n.t("固定展开大纲", "Pin Outline Open"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Rectangle()
                .fill(AexusTokens.hairline)
                .frame(height: 0.75)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(headings) { item in
                        let isActive = (activeHeadingId == item.id)
                        let isRowHovered = (hoveredHeadingId == item.id)
                        Button {
                            onSelectHeading(item.id)
                        } label: {
                            HStack(spacing: 6) {
                                Capsule()
                                    .fill(isActive ? accentColor : (isRowHovered ? accentColor.opacity(0.65) : Color.secondary.opacity(0.25)))
                                    .frame(width: 2.5, height: 14)

                                Text(item.title)
                                    .font(.system(
                                        size: item.level == 1 ? 12.5 : 12,
                                        weight: isActive || item.level == 1 ? .semibold : .regular
                                    ))
                                    .foregroundStyle(isActive ? accentColor : .primary)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }
                            .padding(.leading, CGFloat(max(0, item.level - 1)) * 11 + 8)
                            .padding(.trailing, 8)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(
                                        isActive
                                            ? accentColor.opacity(colorScheme == .dark ? 0.19 : 0.12)
                                            : (isRowHovered ? AexusTokens.hoverFill : Color.clear)
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 6.5))
                        .aexusPointingHand()
                        .onHover { hovering in
                            withAnimation(AexusMotion.microHover) {
                                if hovering {
                                    hoveredHeadingId = item.id
                                } else if hoveredHeadingId == item.id {
                                    hoveredHeadingId = nil
                                }
                            }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 264)

            Rectangle()
                .fill(AexusTokens.hairline)
                .frame(height: 0.75)

            HStack(spacing: 8) {
                Text(L10n.t("\(stats.words) 字", "\(stats.words) \(stats.words == 1 ? "word" : "words")"))
                Text("·")
                Text(L10n.t("约 \(max(1, stats.readingMinutes)) 分钟阅读", "\(max(1, stats.readingMinutes)) min read"))
                if stats.todoTotal > 0 {
                    Spacer()
                    Text("\(stats.todoCompleted)/\(stats.todoTotal) ✓")
                        .foregroundStyle(accentColor)
                }
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
        }
        .frame(width: 232)
        .background(
            .ultraThinMaterial,
            in: RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AexusTokens.Radius.lg, style: .continuous)
                .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.85)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.12), radius: 14, x: 0, y: 6)
    }
}
