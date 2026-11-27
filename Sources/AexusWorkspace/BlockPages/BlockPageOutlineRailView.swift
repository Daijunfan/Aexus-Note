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
    @Environment(\.colorScheme) private var colorScheme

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
                withAnimation(.snappy(duration: 0.18)) {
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
                    .fill(isActive ? accentColor : Color.secondary.opacity(0.36))
                    .frame(width: tickWidth, height: isActive ? 2.5 : 2)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    private var expandedPopoverCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text("OUTLINE")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        isPinnedOpen.toggle()
                    }
                } label: {
                    Image(systemName: isPinnedOpen ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPinnedOpen ? accentColor : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            isPinnedOpen ? accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(isPinnedOpen ? "Unpin outline" : "Pin outline open")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(headings) { item in
                        let isActive = (activeHeadingId == item.id)
                        Button {
                            onSelectHeading(item.id)
                        } label: {
                            HStack(spacing: 6) {
                                Capsule()
                                    .fill(isActive ? accentColor : Color.secondary.opacity(0.25))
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
                            .padding(.vertical, 5)
                            .background(
                                isActive ? accentColor.opacity(colorScheme == .dark ? 0.18 : 0.11) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            .frame(maxHeight: 260)

            Divider()

            HStack(spacing: 8) {
                Text("\(stats.words) words")
                Text("·")
                Text("\(max(1, stats.readingMinutes)) min read")
                if stats.todoTotal > 0 {
                    Spacer()
                    Text("\(stats.todoCompleted)/\(stats.todoTotal) ✓")
                        .foregroundStyle(accentColor)
                }
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(width: 228)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.11), radius: 12, x: 0, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
    }
}
