import SwiftUI
import AexusCore

/// Crisp, zero-bloat keyboard shortcut cheat sheet HUD (`⌘/`).
public struct ShortcutCheatSheetHUDView: View {
    public let appState: AppState
    @State private var query: String = ""

    public init(appState: AppState) {
        self.appState = appState
    }

    private struct Section: Identifiable {
        let id: String
        let title: String
        let items: [(keys: String, label: String)]
    }

    private var sections: [Section] {
        let all: [Section] = [
            Section(id: "nav", title: L10n.t("导航与工作区", "Navigation"), items: [
                ("⌘K", L10n.t("全局快速搜索 / 命令面板", "Global Omni-Search & Commands")),
                ("⌃1", L10n.t("切换到 Notes 笔记", "Switch to Notes")),
                ("⌘5", L10n.t("切换到 Pad 节点流图", "Switch to Pad")),
                ("⌘4", L10n.t("切换到 Map 拓扑图谱", "Switch to Map")),
                ("⌥⌘I", L10n.t("显示/隐藏右侧检查器", "Toggle Inspector")),
                ("⌘/", L10n.t("快捷键速查表", "Shortcut Cheat Sheet")),
                ("⌘,", L10n.t("偏好设置", "Settings"))
            ]),
            Section(id: "notes", title: L10n.t("笔记与编辑", "Notes & Editing"), items: [
                ("⌘N", L10n.t("新建笔记", "New Note")),
                ("⌃⌥⌘N", L10n.t("打开快速笔记浮窗", "Open Quick Note")),
                ("⌘B / ⌘I / ⌘U", L10n.t("粗体 / 斜体 / 下划线", "Bold / Italic / Underline")),
                ("⌘F", L10n.t("页内查找与替换", "Find & Replace")),
                ("⌘+ / ⌘- / ⌘0", L10n.t("缩放界面或选中字号", "Zoom UI or Selection Size")),
                ("/", L10n.t("呼出斜杠块菜单", "Slash Command Menu")),
                ("[[", L10n.t("插入双链笔记引用", "Insert WikiLink"))
            ]),
            Section(id: "canvas", title: L10n.t("Pad 与 Map 画布", "Pad & Map Canvas"), items: [
                ("Double Click", L10n.t("编辑节点/连线标签，或打开绑定笔记", "Edit Node/Edge or Open Bound Note")),
                ("Drag Handle", L10n.t("拖拽单手柄直连节点或新建节点", "Drag Connector Handle to Link / Spawn")),
                ("Delete", L10n.t("删除选中节点或连线", "Delete Selected Node or Edge"))
            ])
        ]
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.compactMap { sec in
            let matched = sec.items.filter { $0.keys.lowercased().contains(q) || $0.label.lowercased().contains(q) }
            return matched.isEmpty ? nil : Section(id: sec.id, title: sec.title, items: matched)
        }
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { appState.sidebarStore.isShortcutCheatSheetPresented = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(appState.sidebarStore.accessibleAccentColor)
                    Text(L10n.t("快捷键速查表", "Keyboard Shortcuts"))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                    Spacer()
                    TextField(L10n.t("筛选快捷键…", "Filter shortcuts…"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 190)
                    Button {
                        appState.sidebarStore.isShortcutCheatSheetPresented = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .aexusPointingHand()
                    .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                HairlineDivider(axis: .horizontal)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(sections) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(AppleNotesTheme.secondaryText)
                                ForEach(section.items, id: \.keys) { item in
                                    HStack {
                                        Text(item.label)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(AppleNotesTheme.primaryText)
                                        Spacer()
                                        Text(item.keys)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(AppleNotesTheme.secondaryText)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .frame(width: 540, height: 460)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AppleNotesTheme.hairlineDivider, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
        }
        .onExitCommand { appState.sidebarStore.isShortcutCheatSheetPresented = false }
    }
}
