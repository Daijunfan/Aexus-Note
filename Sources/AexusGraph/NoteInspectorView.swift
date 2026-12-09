import Foundation
import SwiftUI
import AexusCore

/// Crisp macOS right-hand Note Inspector featuring Outline, Stats, Tags, Links & Backlinks,
/// Connected Studios, Draw.io Backlinks, Mini Local Graph, and Version History with Diff & Restore.
public struct NoteInspectorView: View {
    public let note: Note
    public let backlinks: [NoteLink]
    public let outgoingLinks: [NoteLink]
    public let allNotes: [Note]
    public let allFolders: [Folder]
    public let versions: [NoteVersion]
    public let drawioBacklinks: [DrawioNoteBacklink]
    public let crossLinks: [ResolvedCrossLinkSummary]
    public let onSelectNote: (UUID) -> Void
    public let onSelectHeading: (UUID) -> Void
    public let onAddTag: (String) -> Void
    public let onRemoveTag: (String) -> Void
    public let onSaveVersionSnapshot: () -> Void
    public let onRestoreVersion: (NoteVersion) -> Void
    public let onOpenFullGraph: () -> Void
    public let onLocateInDrawio: ((DrawioNoteBacklink) -> Void)?
    public let onCompileNoteToDrawio: (() -> Void)?
    public let onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)?
    public let onConvertToBlockPage: (() -> Void)?
    private let explicitLockedRedacted: Bool?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isOutlineExpanded = true
    @State private var isStatsExpanded = true
    @State private var isTagsExpanded = true
    @State private var isLinksExpanded = true
    @State private var isConnectedStudiosExpanded = true
    @State private var isDrawioExpanded = true
    @State private var isMiniGraphExpanded = true
    @State private var isHistoryExpanded = true
    @State private var isAddingTag = false
    @State private var newTagDraft = ""
    @State private var expandedDiffVersionIds: Set<UUID> = []
    @FocusState private var isTagInputFocused: Bool

    public init(
        note: Note,
        backlinks: [NoteLink],
        outgoingLinks: [NoteLink],
        allNotes: [Note],
        allFolders: [Folder],
        versions: [NoteVersion],
        drawioBacklinks: [DrawioNoteBacklink] = [],
        crossLinks: [ResolvedCrossLinkSummary] = [],
        onSelectNote: @escaping (UUID) -> Void,
        onSelectHeading: @escaping (UUID) -> Void,
        onAddTag: @escaping (String) -> Void,
        onRemoveTag: @escaping (String) -> Void,
        onSaveVersionSnapshot: @escaping () -> Void,
        onRestoreVersion: @escaping (NoteVersion) -> Void,
        onOpenFullGraph: @escaping () -> Void,
        onLocateInDrawio: ((DrawioNoteBacklink) -> Void)? = nil,
        onCompileNoteToDrawio: (() -> Void)? = nil,
        onOpenCrossLink: ((ResolvedCrossLinkSummary) -> Void)? = nil,
        onConvertToBlockPage: (() -> Void)? = nil,
        isLockedRedacted: Bool? = nil
    ) {
        self.note = note
        self.backlinks = backlinks
        self.outgoingLinks = outgoingLinks
        self.allNotes = allNotes
        self.allFolders = allFolders
        self.versions = versions
        self.drawioBacklinks = drawioBacklinks
        self.crossLinks = crossLinks
        self.onSelectNote = onSelectNote
        self.onSelectHeading = onSelectHeading
        self.onAddTag = onAddTag
        self.onRemoveTag = onRemoveTag
        self.onSaveVersionSnapshot = onSaveVersionSnapshot
        self.onRestoreVersion = onRestoreVersion
        self.onOpenFullGraph = onOpenFullGraph
        self.onLocateInDrawio = onLocateInDrawio
        self.onCompileNoteToDrawio = onCompileNoteToDrawio
        self.onOpenCrossLink = onOpenCrossLink
        self.onConvertToBlockPage = onConvertToBlockPage
        self.explicitLockedRedacted = isLockedRedacted
    }

    // MARK: - Derived Data

    private var notesById: [UUID: Note] { Dictionary(uniqueKeysWithValues: allNotes.map { ($0.id, $0) }) }
    private var foldersById: [UUID: Folder] { Dictionary(uniqueKeysWithValues: allFolders.map { ($0.id, $0) }) }
    private var outlineItems: [OutlineHeadingItem] { OutlineExtractor.extractHierarchy(from: note.document) }
    private var stats: NoteStatistics { OutlineExtractor.computeStatistics(for: note) }
    private var currentPlainText: String {
        note.plainText.isEmpty ? LinkAndTagParser.renderPlainText(from: note.document) : note.plainText
    }
    private var isLockedRedacted: Bool {
        if let explicitLockedRedacted { return explicitLockedRedacted }
        return note.isLocked && currentPlainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated internal static func filterVisibleOutgoingLinks(_ links: [NoteLink], notesById: [UUID: Note]) -> [NoteLink] {
        links.filter { guard let t = notesById[$0.targetNoteId] else { return false }; return !t.isDeleted && !t.isLocked }
    }

    nonisolated internal static func filterVisibleBacklinks(_ links: [NoteLink], notesById: [UUID: Note]) -> [NoteLink] {
        links.filter { guard let s = notesById[$0.sourceNoteId] else { return false }; return !s.isDeleted && !s.isLocked }
    }

    private var visibleOutgoingLinks: [NoteLink] { Self.filterVisibleOutgoingLinks(outgoingLinks, notesById: notesById) }
    private var visibleBacklinks: [NoteLink] { Self.filterVisibleBacklinks(backlinks, notesById: notesById) }
    private var miniGraphLinks: [NoteLink] {
        var unique: [String: NoteLink] = [:]
        for l in visibleOutgoingLinks { unique[l.id] = l }
        for l in visibleBacklinks { unique[l.id] = l }
        return Array(unique.values)
    }
    private var sortedVersions: [NoteVersion] { versions.sorted { $0.createdAt > $1.createdAt } }
    private var accentInk: Color { GraphTheme.accessibleAccentInk(for: colorScheme) }

    // MARK: - Body

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard

                if isLockedRedacted {
                    lockedPlaceholder
                } else {
                    section(L10n.t("大纲", "Outline"), icon: "list.bullet.indent", isExpanded: $isOutlineExpanded) {
                        outlineBody
                    }
                    section(L10n.t("统计", "Stats"), icon: "chart.bar", isExpanded: $isStatsExpanded) {
                        statsBody
                    }
                    section(L10n.t("标签", "Tags"), icon: "tag", isExpanded: $isTagsExpanded) {
                        tagsBody
                    }
                    section(L10n.t("双向链接", "Links"), icon: "link", isExpanded: $isLinksExpanded) {
                        linksBody
                    }
                    if !crossLinks.isEmpty {
                        section(L10n.t("关联工作区", "Connected Studios"), icon: "square.stack.3d.up", isExpanded: $isConnectedStudiosExpanded) {
                            crossLinksBody
                        }
                    }
                    if !drawioBacklinks.isEmpty || onCompileNoteToDrawio != nil {
                        section(L10n.t("Pad 节点流图", "Pad Diagrams"), icon: "rectangle.3.group", isExpanded: $isDrawioExpanded) {
                            drawioBody
                        }
                    }
                    section(L10n.t("局部图谱", "Local Graph"), icon: "circle.hexagongrid", isExpanded: $isMiniGraphExpanded) {
                        miniGraphBody
                    }
                    section(L10n.t("版本历史", "History"), icon: "clock.arrow.circlepath", isExpanded: $isHistoryExpanded) {
                        historyBody
                    }
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: note.id) { _, _ in
            isAddingTag = false
            newTagDraft = ""
            isTagInputFocused = false
            expandedDiffVersionIds = []
        }
    }

    // MARK: - Header & Quick Actions

    private var headerCard: some View {
        let folder = foldersById[note.folderId]
        let folderHex = GraphTheme.resolvedFolderColorHex(folderId: note.folderId, explicitHex: folder?.colorHex)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(GraphTheme.swiftUIColor(hex: folderHex)).frame(width: 8, height: 8)
                Text(folder?.name ?? L10n.t("所有笔记", "All Notes"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let onConvertToBlockPage {
                    Button(action: onConvertToBlockPage) {
                        Label(L10n.t("转为块页面", "Block Page"), systemImage: "doc.richtext")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            Text(note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 8))
    }

    private var lockedPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 20)).foregroundStyle(.secondary)
            Text(L10n.t("解锁后查看大纲、标签与关联信息", "Unlock note to inspect outline, tags, and links"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
    }

    // MARK: - Sections

    private func section<Content: View>(
        _ title: String,
        icon: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .foregroundStyle(.tertiary)
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentInk)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                content()
            }
        }
    }

    @ViewBuilder
    private var outlineBody: some View {
        if outlineItems.isEmpty {
            Text(L10n.t("暂无标题大纲", "No headings yet"))
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(outlineItems) { item in
                    Button { onSelectHeading(item.id) } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.level == 0 ? GraphTheme.accentYellow : Color.secondary.opacity(0.45))
                                .frame(width: 5, height: 5)
                            Text(item.text)
                                .font(.system(size: 11.5, weight: item.level == 0 ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.leading, CGFloat(min(item.level, 3)) * 10)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var statsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                statCell(value: "\(stats.wordCount)", label: L10n.t("字数", "Words"))
                statCell(value: "\(stats.characterCount)", label: L10n.t("字符", "Chars"))
                statCell(value: "\(stats.readingTimeMinutes)m", label: L10n.t("阅读", "Read"))
            }
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))

            if stats.checklistProgress.total > 0 {
                let p = stats.checklistProgress
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L10n.t("待办进度", "Checklist")).font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(p.completed)/\(p.total)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(p.isComplete ? Color.green : GraphTheme.accentYellow)
                                .frame(width: geo.size.width * CGFloat(p.ratio))
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var tagsBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !note.tags.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(note.tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)").font(.system(size: 11, weight: .medium)).lineLimit(1)
                            Button { onRemoveTag(tag) } label: {
                                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(GraphTheme.accentYellow.opacity(colorScheme == .dark ? 0.16 : 0.14), in: Capsule())
                    }
                }
            }

            if isAddingTag {
                HStack(spacing: 6) {
                    TextField(L10n.t("输入标签…", "Add tag…"), text: $newTagDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .focused($isTagInputFocused)
                        .onSubmit(commitNewTag)
                        .onExitCommand { newTagDraft = ""; isAddingTag = false; isTagInputFocused = false }
                    Button(L10n.t("添加", "Add"), action: commitNewTag)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            } else {
                Button {
                    isAddingTag = true
                    DispatchQueue.main.async { isTagInputFocused = true }
                } label: {
                    Label(L10n.t("添加标签", "Add Tag"), systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accentInk)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commitNewTag() {
        let cleaned = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if !cleaned.isEmpty { onAddTag(cleaned) }
        newTagDraft = ""
        isAddingTag = false
    }

    @ViewBuilder
    private var linksBody: some View {
        if visibleOutgoingLinks.isEmpty && visibleBacklinks.isEmpty {
            Text(L10n.t("输入 [[笔记名]] 创建双链", "Type [[Note]] to create links"))
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !visibleOutgoingLinks.isEmpty {
                    Text(L10n.t("出链 (\(visibleOutgoingLinks.count))", "Outgoing (\(visibleOutgoingLinks.count))"))
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(visibleOutgoingLinks, id: \.id) { link in
                        if let target = notesById[link.targetNoteId] {
                            linkRow(note: target, icon: "arrow.up.right")
                        }
                    }
                }
                if !visibleBacklinks.isEmpty {
                    Text(L10n.t("反链 (\(visibleBacklinks.count))", "Backlinks (\(visibleBacklinks.count))"))
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(visibleBacklinks, id: \.id) { link in
                        if let src = notesById[link.sourceNoteId] {
                            linkRow(note: src, icon: "arrow.down.left")
                        }
                    }
                }
            }
        }
    }

    private func linkRow(note target: Note, icon: String) -> some View {
        let folder = foldersById[target.folderId]
        let hex = GraphTheme.resolvedFolderColorHex(folderId: target.folderId, explicitHex: folder?.colorHex)
        return Button { onSelectNote(target.id) } label: {
            HStack(spacing: 6) {
                Circle().fill(GraphTheme.swiftUIColor(hex: hex)).frame(width: 6, height: 6)
                Text(target.title.isEmpty ? L10n.t("无标题笔记", "Untitled") : target.title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: icon).font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var crossLinksBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(crossLinks) { item in
                Button { onOpenCrossLink?(item) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.iconName)
                            .font(.system(size: 11))
                            .foregroundStyle(accentInk)
                        Text(item.title)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.forward").font(.system(size: 9.5)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var drawioBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(drawioBacklinks) { item in
                Button { onLocateInDrawio?(item) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(GraphTheme.swiftUIColor(hex: item.diagramAccentHex)).frame(width: 6, height: 6)
                        Text(item.diagramTitle).font(.system(size: 11.5)).lineLimit(1)
                        Spacer()
                        Text(item.cellLabel).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            if let onCompileNoteToDrawio {
                Button(action: onCompileNoteToDrawio) {
                    Label(L10n.t("生成 Pad 节点流图", "Compile to Pad Diagram"), systemImage: "flowchart")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accentInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(GraphTheme.accentYellow.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var miniGraphBody: some View {
        VStack(spacing: 8) {
            if miniGraphLinks.isEmpty {
                Text(L10n.t("暂无直接关联节点", "No directly linked notes"))
                    .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            } else {
                KnowledgeGraphView(
                    notes: allNotes,
                    folders: allFolders,
                    links: miniGraphLinks,
                    selectedNoteId: note.id,
                    isMiniMode: true,
                    onSelectNote: onSelectNote
                )
                .frame(height: 175)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.03), in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Button(action: onOpenFullGraph) {
                Label(L10n.t("在 Map 中打开", "Open in Map"), systemImage: "circle.hexagongrid.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accentInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(GraphTheme.accentYellow.opacity(colorScheme == .dark ? 0.16 : 0.13), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
        }
    }

    private var historyBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onSaveVersionSnapshot) {
                Label(L10n.t("保存当前快照", "Save Snapshot"), systemImage: "camera.aperture")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accentInk)
            }
            .buttonStyle(.plain)

            if sortedVersions.isEmpty {
                Text(L10n.t("暂无历史快照", "No snapshots yet"))
                    .font(.system(size: 11.5)).foregroundStyle(.tertiary)
            } else {
                ForEach(sortedVersions.prefix(12)) { version in
                    let isExpanded = expandedDiffVersionIds.contains(version.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(version.createdAt, style: .relative)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                            Button(isExpanded ? L10n.t("收起", "Hide") : L10n.t("对比", "Diff")) {
                                if isExpanded { expandedDiffVersionIds.remove(version.id) }
                                else { expandedDiffVersionIds.insert(version.id) }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(accentInk)

                            Button(L10n.t("恢复", "Restore")) {
                                onRestoreVersion(version)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        if isExpanded {
                            let diff = VersionDiffEngine.diff(snapshotText: version.plainText, currentText: currentPlainText)
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(diff.lines.prefix(24)) { line in
                                    let prefix = line.kind == .added ? "+" : (line.kind == .removed ? "-" : " ")
                                    Text("\(prefix) \(line.text)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(line.kind == .added ? .green : (line.kind == .removed ? .red : .secondary))
                                        .lineLimit(2)
                                }
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
    }
}
