import Foundation
import SwiftUI
import AexusCore

// MARK: - Xmind Right-Edge Sliding Format Inspector (Zero Cut-Off Popover Clutter)

/// Native macOS Xmind Format Inspector panel sliding gracefully from the right edge of the canvas.
/// Houses miniature mind-map visual theme thumbnails, 10-structure grid, branch/line styles, and filters.
struct XmindFormatInspectorView: View {
    let folders: [Folder]
    let palette: DiagramCanvasPalette
    @Binding var flowDirectionRaw: String
    @Binding var xmindThemeRaw: String
    @Binding var nodeVisualStyleRaw: String
    @Binding var branchColorModeRaw: String
    @Binding var lineStyleRaw: String
    @Binding var isLocalScope: Bool
    @Binding var localDepth: Int
    @Binding var folderFilterId: UUID?
    @Binding var includeSharedTagEdges: Bool
    @Binding var snapToGrid: Bool
    let onClose: () -> Void

    private var activeDirection: DiagramFlowDirection {
        DiagramFlowDirection(rawValue: flowDirectionRaw) ?? .mindMap
    }

    private var activeTheme: XmindColorTheme {
        XmindColorTheme(rawValue: xmindThemeRaw) ?? .rainbow
    }

    private var activeNodeStyle: XmindNodeVisualStyle {
        XmindNodeVisualStyle(rawValue: nodeVisualStyleRaw) ?? .topic
    }

    private var activeBranchMode: XmindBranchColorMode {
        XmindBranchColorMode(rawValue: branchColorModeRaw) ?? .rainbow
    }

    private var activeLineStyle: XmindLineStyle {
        XmindLineStyle(rawValue: lineStyleRaw) ?? .automatic
    }

    var body: some View {
        VStack(spacing: 0) {
            // Inspector Header
            HStack {
                Text("Format")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.chipFill))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle()
                .fill(palette.hudBorder)
                .frame(height: 0.75)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    structureGridSection
                    sectionDivider
                    themeGallerySection
                    sectionDivider
                    appearanceSection
                    sectionDivider
                    canvasFiltersSection
                }
                .padding(14)
            }
        }
        .frame(width: 256)
        .background(palette.toolbarBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(palette.hudBorder)
                .frame(width: 0.75)
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.35 : 0.08), radius: 14, x: -4, y: 0)
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(palette.hudBorder)
            .frame(height: 0.75)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .bold))
            .tracking(0.75)
            .foregroundStyle(palette.tertiaryText)
    }

    // MARK: - 1. 10-Structure Visual Picker Grid

    private var structureGridSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("STRUCTURE")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(DiagramFlowDirection.allCases) { dir in
                    let isSelected = activeDirection == dir
                    Button {
                        flowDirectionRaw = dir.rawValue
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: dir.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.accentColor : palette.secondaryText)
                                .frame(width: 16)
                            Text(dir.compactMenuLabel)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.85) : Color.clear, lineWidth: 1.1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 2. Miniature Mind-Map Color Theme Gallery

    private var themeGallerySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("COLOR THEME")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(XmindColorTheme.allCases) { themeOption in
                    let isActive = activeTheme == themeOption
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            xmindThemeRaw = themeOption.rawValue
                        }
                    } label: {
                        VStack(spacing: 5) {
                            // Miniature live mind-map skeleton preview!
                            MiniMindMapThemeThumbnail(theme: themeOption)
                                .frame(height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Text(themeOption.displayName)
                                .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(isActive ? palette.primaryText : palette.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isActive ? Color.accentColor.opacity(palette.isDark ? 0.18 : 0.10) : palette.chipFill.opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    isActive ? Color.accentColor : palette.hudBorder,
                                    lineWidth: isActive ? 1.8 : 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 3. Topic Style, Branch Colors & Connector Line Style

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("TOPIC STYLE")
                HStack(spacing: 6) {
                    ForEach(XmindNodeVisualStyle.allCases) { style in
                        let selected = activeNodeStyle == style
                        Button {
                            nodeVisualStyleRaw = style.rawValue
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: style == .topic ? "sparkle" : "rectangle.text.magnifyingglass")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(style.displayName)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("BRANCH COLOR")
                HStack(spacing: 5) {
                    ForEach(XmindBranchColorMode.allCases) { mode in
                        let selected = activeBranchMode == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                branchColorModeRaw = mode.rawValue
                            }
                        } label: {
                            Text(mode == .rainbow ? "Rainbow" : (mode == .folder ? "Folders" : "Mono"))
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("BRANCH LINE")
                HStack(spacing: 5) {
                    ForEach(XmindLineStyle.allCases) { line in
                        let selected = activeLineStyle == line
                        Button {
                            lineStyleRaw = line.rawValue
                        } label: {
                            Text(line.displayName)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? palette.primaryText : palette.secondaryText)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(selected ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 4. Scope, Folder Filter & Toggles

    private var canvasFiltersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("CANVAS & FILTERS")

            HStack(spacing: 5) {
                scopePill("All", active: !isLocalScope) { isLocalScope = false }
                scopePill("1-Hop", active: isLocalScope && localDepth == 1) { isLocalScope = true; localDepth = 1 }
                scopePill("2-Hop", active: isLocalScope && localDepth == 2) { isLocalScope = true; localDepth = 2 }
            }

            if !folders.isEmpty {
                Picker("Folder", selection: $folderFilterId) {
                    Text("All Folders").tag(UUID?.none)
                    ForEach(folders.sorted(by: { $0.sortOrder < $1.sortOrder })) { folder in
                        Text(folder.name).tag(UUID?.some(folder.id))
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            Toggle("Show #Tag Links", isOn: $includeSharedTagEdges)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)

            Toggle("Snap on Drop", isOn: $snapToGrid)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 12))
                .foregroundStyle(palette.primaryText)
        }
    }

    private func scopePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? palette.primaryText : palette.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(palette.isDark ? 0.22 : 0.12) : palette.chipFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(active ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

/// Crisp procedural miniature mind-map thumbnail rendered inside each Color Theme card.
private struct MiniMindMapThemeThumbnail: View {
    let theme: XmindColorTheme

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let bg = GraphTheme.swiftUIColor(hex: theme.canvasBackgroundHex)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bg))

            let cx = size.width * 0.5
            let cy = size.height * 0.5
            let colors = theme.branchPaletteHexes.map { GraphTheme.swiftUIColor(hex: $0) }
            let targets: [(CGPoint, Int)] = [
                (CGPoint(x: size.width * 0.84, y: size.height * 0.28), 0),
                (CGPoint(x: size.width * 0.84, y: size.height * 0.72), 1),
                (CGPoint(x: size.width * 0.16, y: size.height * 0.28), 2),
                (CGPoint(x: size.width * 0.16, y: size.height * 0.72), 3)
            ]

            for (pt, idx) in targets {
                let c = colors[idx % colors.count]
                var curve = Path()
                curve.move(to: CGPoint(x: cx, y: cy))
                let midX = (cx + pt.x) * 0.5
                curve.addCurve(
                    to: pt,
                    control1: CGPoint(x: midX, y: cy),
                    control2: CGPoint(x: midX, y: pt.y)
                )
                context.stroke(curve, with: .color(c), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

                let pillRect = CGRect(x: pt.x - 10, y: pt.y - 3.5, width: 20, height: 7)
                context.fill(Path(roundedRect: pillRect, cornerRadius: 3), with: .color(c))
            }

            let centerRect = CGRect(x: cx - 15, y: cy - 6, width: 30, height: 12)
            context.fill(
                Path(roundedRect: centerRect, cornerRadius: 4.5),
                with: .color(GraphTheme.swiftUIColor(hex: theme.centralTopicHex))
            )
        }
    }
}
