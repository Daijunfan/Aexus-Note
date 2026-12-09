import SwiftUI
import AexusCore
import AexusWorkspace

/// Lightweight host mounting the `⌘K` Global Omni-Search & Command Palette overlay.
public struct GlobalOmniSearchHostOverlay: View {
    public let appState: AppState
    @ObservedObject private var controller = GlobalOmniSearchController.shared

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        if controller.isPresented {
            GlobalOmniSearchOverlay(appState: appState, controller: controller)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(50)
        }
    }
}

private struct GlobalOmniSearchOverlay: View {
    let appState: AppState
    @ObservedObject var controller: GlobalOmniSearchController

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isSearchFocused: Bool

    private struct SearchHit: Identifiable {
        let id: String
        let icon: String
        let color: Color
        let title: String
        let subtitle: String
        let badge: String
        let action: () -> Void
    }

    private var isCommandMode: Bool {
        controller.activeCategory == .commands || query.trimmingCharacters(in: .whitespaces).hasPrefix(">")
    }

    private var cleanQuery: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(">") {
            return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    private var hits: [SearchHit] {
        let q = cleanQuery.lowercased()
        if isCommandMode {
            let cmds: [SearchHit] = [
                SearchHit(id: "cmd-new-note", icon: "square.and.pencil", color: .orange,
                          title: L10n.t("新建笔记", "New Note"), subtitle: "⌘N", badge: L10n.t("命令", "Command")) {
                    appState.createNewNote(isQuickNote: false)
                },
                SearchHit(id: "cmd-new-page", icon: "doc.richtext", color: .blue,
                          title: L10n.t("新建块页面", "New Block Page"), subtitle: "⌥⌘N", badge: L10n.t("命令", "Command")) {
                    _ = appState.createPage(.notion)
                },
                SearchHit(id: "cmd-new-pad", icon: "rectangle.3.group", color: .teal,
                          title: L10n.t("新建 Pad 节点流图", "New Pad Diagram"), subtitle: "Pad", badge: L10n.t("命令", "Command")) {
                    appState.drawioStore.bootstrapIfNeeded()
                    let created = appState.drawioStore.createBlankDiagram(isDark: appState.resolvedIsDarkAppearance)
                    appState.openDrawioStudio(diagramId: created?.id)
                },
                SearchHit(id: "cmd-new-map", icon: "point.3.connected.trianglepath.dotted", color: .purple,
                          title: L10n.t("新建 Map 拓扑图谱", "New Topology Map"), subtitle: "Map", badge: L10n.t("命令", "Command")) {
                    appState.openNoteTopologyStudio()
                    _ = appState.topologyMapStore.createMap(title: L10n.t("新建图谱", "New Map"))
                },
                SearchHit(id: "cmd-shortcuts", icon: "keyboard", color: .secondary,
                          title: L10n.t("打开快捷键速查表", "Open Shortcut Cheat Sheet"), subtitle: "⌘/", badge: L10n.t("命令", "Command")) {
                    appState.sidebarStore.isShortcutCheatSheetPresented = true
                },
                SearchHit(id: "cmd-inspector", icon: "sidebar.right", color: .secondary,
                          title: L10n.t("切换右侧检查器", "Toggle Inspector"), subtitle: "⌥⌘I", badge: L10n.t("命令", "Command")) {
                    appState.toggleInspector()
                }
            ]
            guard !q.isEmpty else { return cmds }
            return cmds.filter { $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q) }
        }

        var results: [SearchHit] = []
        let cat = controller.activeCategory

        // 1. Notes
        if cat == .all || cat == .notes {
            let notes = appState.activeNoteSummaries.filter {
                q.isEmpty || $0.title.lowercased().contains(q) || (!$0.isLocked && $0.snippet.lowercased().contains(q))
            }.prefix(12)
            for n in notes {
                results.append(SearchHit(
                    id: "note-\(n.id.uuidString)",
                    icon: n.isLocked ? "lock.doc" : "doc.text",
                    color: .orange,
                    title: n.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : n.title,
                    subtitle: n.isLocked ? L10n.t("已加密", "Locked") : n.snippet,
                    badge: "Note"
                ) {
                    appState.navigateToNote(id: n.id)
                })
            }
        }

        // 2. Notion Block Pages
        if cat == .all || cat == .notes || cat == .workspace {
            let pages = appState.blockWorkspaceStore.pages.filter {
                !$0.isDeleted && (q.isEmpty || $0.title.lowercased().contains(q))
            }.prefix(8)
            for p in pages {
                results.append(SearchHit(
                    id: "page-\(p.id.uuidString)",
                    icon: p.icon.isEmpty ? "doc.richtext" : p.icon,
                    color: .blue,
                    title: p.title.isEmpty ? L10n.t("无标题页面", "Untitled Page") : p.title,
                    subtitle: L10n.t("块页面", "Block Page"),
                    badge: "Page"
                ) {
                    appState.openBlockWorkspace(pageId: p.id)
                })
            }
        }

        // 3. Pad Diagrams
        if cat == .all || cat == .canvas {
            let diags = appState.drawioStore.diagrams.filter {
                q.isEmpty || $0.title.lowercased().contains(q)
            }.prefix(6)
            for d in diags {
                results.append(SearchHit(
                    id: "pad-\(d.id.uuidString)",
                    icon: "rectangle.3.group",
                    color: .teal,
                    title: d.title,
                    subtitle: L10n.t("Pad 节点流图", "Pad Diagram"),
                    badge: "Pad"
                ) {
                    appState.openDrawioStudio(diagramId: d.id)
                })
            }
        }

        // 4. Topology Maps
        if cat == .all || cat == .canvas {
            let maps = appState.topologyMapStore.maps.filter {
                q.isEmpty || $0.title.lowercased().contains(q)
            }.prefix(6)
            for m in maps {
                results.append(SearchHit(
                    id: "map-\(m.id.uuidString)",
                    icon: "point.3.connected.trianglepath.dotted",
                    color: .purple,
                    title: m.title,
                    subtitle: L10n.t("\(m.nodes.count) 节点 · \(m.edges.count) 连线", "\(m.nodes.count) nodes · \(m.edges.count) edges"),
                    badge: "Map"
                ) {
                    appState.openNoteTopologyStudio()
                    appState.topologyMapStore.selectMap(id: m.id)
                })
            }
        }

        // 5. Attachments
        if cat == .attachments {
            let visible = appState.sidebarStore.snapshot.attachments.visibleAttachments.filter {
                q.isEmpty || $0.filename.lowercased().contains(q) || ($0.ocrText?.lowercased().contains(q) ?? false)
            }.prefix(16)
            for att in visible {
                let iconName: String = {
                    switch att.kind {
                    case .image: return "photo"
                    case .sketch: return "scribble.variable"
                    case .pdf: return "doc.richtext"
                    case .audio: return "waveform"
                    case .file: return "doc.fill"
                    }
                }()
                results.append(SearchHit(
                    id: "att-\(att.id.uuidString)",
                    icon: iconName,
                    color: .indigo,
                    title: att.filename,
                    subtitle: att.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    badge: L10n.t("附件", "File")
                ) {
                    appState.openAttachmentSource(att)
                })
            }
        }

        return results
    }

    var body: some View {
        let items = hits
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture { controller.dismiss() }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: isCommandMode ? "terminal" : "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(appState.sidebarStore.accessibleAccentColor)

                    TextField(
                        L10n.t("搜索笔记、页面、Pad、Map，或输入 > 执行命令…", "Search Notes, Pages, Pad, Map, or type > for commands…"),
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isSearchFocused)
                    .onSubmit {
                        if items.indices.contains(selectedIndex) {
                            let action = items[selectedIndex].action
                            controller.dismiss()
                            action()
                        }
                    }

                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                HairlineDivider(axis: .horizontal)

                if items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text(L10n.t("未找到匹配结果", "No matching results"))
                            .font(.system(size: 13))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, hit in
                                    let isSelected = idx == selectedIndex
                                    Button {
                                        controller.dismiss()
                                        hit.action()
                                    } label: {
                                        HStack(spacing: 10) {
                                            Group {
                                                if hit.icon.isEmpty || hit.icon.contains(".") || hit.icon.allSatisfy(\.isASCII) {
                                                    Image(systemName: (!hit.icon.isEmpty && AexusSymbolCache.isValid(hit.icon)) ? hit.icon : "doc.richtext")
                                                        .font(.system(size: 13, weight: .medium))
                                                        .foregroundStyle(hit.color)
                                                } else {
                                                    Text(hit.icon).font(.system(size: 13))
                                                }
                                            }
                                            .frame(width: 24, height: 24)
                                            .background(hit.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))

                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(hit.title)
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(AppleNotesTheme.primaryText)
                                                    .lineLimit(1)
                                                if !hit.subtitle.isEmpty {
                                                    Text(hit.subtitle)
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(AppleNotesTheme.secondaryText)
                                                        .lineLimit(1)
                                                }
                                            }

                                            Spacer()

                                            Text(hit.badge)
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(AppleNotesTheme.secondarySurface, in: Capsule())
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isSelected ? appState.sidebarStore.accessibleAccentColor.opacity(0.16) : .clear)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .id(hit.id)
                                    .buttonStyle(.plain)
                                    .aexusPointingHand()
                                    .onHover { if $0 { selectedIndex = idx } }
                                }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 360)
                        .onChange(of: selectedIndex) { _, newIdx in
                            guard items.indices.contains(newIdx) else { return }
                            proxy.scrollTo(items[newIdx].id)
                        }
                    }
                }
            }
            .frame(width: 580)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 28, y: 14)
            .padding(.bottom, 80)
        }
        .onAppear {
            if let seed = controller.initialSeedQuery {
                query = seed
                controller.initialSeedQuery = nil
            }
            selectedIndex = 0
            isSearchFocused = true
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.escape) {
            controller.dismiss()
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !items.isEmpty { selectedIndex = min(items.count - 1, selectedIndex + 1) }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !items.isEmpty { selectedIndex = max(0, selectedIndex - 1) }
            return .handled
        }
    }
}
