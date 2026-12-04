import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - Left Sidebar Panel for Standalone XMind MindMap Studio (`.mindmap`)

public struct MindMapSidebarPanel: View {
    @ObservedObject public var store: MindMapStudioStore
    public var availableNotes: [Note]
    public var accentColor: Color
    public var accentHex: String
    public var uiZoomScale: CGFloat
    public var onActivateStudio: (() -> Void)?

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var filterText: String = ""
    @State private var isTemplatesExpanded: Bool = false
    @State private var isNoteCompilerExpanded: Bool = false
    @State private var renamingId: UUID? = nil
    @State private var renameDraft: String = ""
    @State private var hoveredDocId: UUID? = nil
    @State private var hoveredTemplateId: String? = nil
    @State private var hoveredNoteId: UUID? = nil
    @State private var isNewHovered: Bool = false
    @State private var isImportHovered: Bool = false

    public init(
        store: MindMapStudioStore,
        availableNotes: [Note] = [],
        accentColor: Color = Color(red: 0.898, green: 0.663, blue: 0.0),
        accentHex: String = "#E5A900",
        uiZoomScale: CGFloat = 1.0,
        onActivateStudio: (() -> Void)? = nil
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = max(0.8, min(1.35, uiZoomScale))
        self.onActivateStudio = onActivateStudio
    }

    private var filteredDocuments: [MindMapDocument] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.documents }
        return store.documents.filter { doc in
            doc.title.lowercased().contains(q)
                || doc.nodes.contains(where: { $0.title.lowercased().contains(q) })
        }
    }

    private var favoriteDocs: [MindMapDocument] {
        filteredDocuments.filter(\.isFavorite)
    }

    private var regularDocs: [MindMapDocument] {
        filteredDocuments.filter { !$0.isFavorite }
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            headerSection
            Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5)
            searchAndQuickActionsSection
            Rectangle().fill(MindMapStudioPalette.hairline).frame(height: 0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !favoriteDocs.isEmpty {
                        documentListSection(title: L10n.t("星标导图", "Favorites"), docs: favoriteDocs)
                    }

                    documentListSection(
                        title: L10n.t("思维导图 (\(filteredDocuments.count))", "Mind Maps (\(filteredDocuments.count))"),
                        docs: favoriteDocs.isEmpty ? filteredDocuments : regularDocs
                    )

                    templatesGallerySection

                    if !availableNotes.isEmpty {
                        compileFromNoteSection
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MindMapStudioPalette.sidebarBackground)
        .onAppear {
            store.bootstrapIfNeeded()
        }
    }

    // MARK: - Header & Quick Bar

    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 14 * uiZoomScale, weight: .semibold))
                .foregroundStyle(accentColor)

            Text(L10n.t("思维导图", "Mind Map"))
                .font(.system(size: 15 * uiZoomScale, weight: .bold))
                .foregroundStyle(MindMapStudioPalette.primaryInk)

            Spacer()

            Button {
                store.presentImportPanel()
                onActivateStudio?()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12.5 * uiZoomScale, weight: .medium))
                    .foregroundStyle(isImportHovered ? MindMapStudioPalette.primaryInk : MindMapStudioPalette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .background(
                        isImportHovered ? MindMapStudioPalette.hoverSurface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isImportHovered = $0 }
            .mindMapPointingHand()
            .help(L10n.t("导入 .xmind / .opml / Markdown 大纲", "Import .xmind / .opml / Markdown outline"))

            Button {
                withAnimation(MindMapStudioMotion.snappySpring) {
                    _ = store.createNewDocument()
                    onActivateStudio?()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .bold))
                    Text(L10n.t("新建", "New"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 9.5)
                .padding(.vertical, 5)
                .background(
                    isNewHovered ? accentColor.opacity(0.24) : accentColor.opacity(0.16),
                    in: Capsule()
                )
                .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .onHover { isNewHovered = $0 }
            .mindMapPointingHand()
            .help(L10n.t("新建独立思维导图", "Create new Mind Map"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var searchAndQuickActionsSection: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MindMapStudioPalette.tertiaryInk)

            TextField(L10n.t("过滤导图或节点标题…", "Filter maps or topics…"), text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 13 * uiZoomScale))

            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .mindMapPointingHand()
                .help(L10n.t("清空筛选", "Clear filter"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(MindMapStudioPalette.elevatedCardSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Document Rows

    @ViewBuilder
    private func documentListSection(title: String, docs: [MindMapDocument]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11 * uiZoomScale, weight: .bold))
                .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                .padding(.horizontal, 6)

            if docs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(accentColor)
                        .frame(width: 36, height: 36)
                        .background(accentColor.opacity(0.12), in: Circle())
                    Text(filterText.isEmpty ? L10n.t("暂无思维导图", "No mind maps yet") : L10n.t("没有匹配的导图", "No matching mind maps"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(MindMapStudioPalette.secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ForEach(docs) { doc in
                    documentRow(doc)
                }
            }
        }
    }

    private func documentRow(_ doc: MindMapDocument) -> some View {
        let isSelected = (store.activeDocument?.id == doc.id)
        let isHovered = (hoveredDocId == doc.id)

        return HStack(spacing: 9) {
            Image(systemName: doc.structure.systemImage)
                .font(.system(size: 13 * uiZoomScale, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                .frame(width: 24, height: 24)
                .background(
                    (isSelected ? accentColor.opacity(0.15) : MindMapStudioPalette.elevatedCardSurface),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )

            if renamingId == doc.id {
                AexusStyledInlineRenameField(
                    initialText: renameDraft.isEmpty ? doc.title : renameDraft,
                    placeholder: L10n.t("导图标题", "Map Title"),
                    fontSize: 13.5 * uiZoomScale,
                    fontWeight: .medium,
                    accentColor: accentColor,
                    fillColor: MindMapStudioPalette.elevatedCardSurface,
                    height: 22,
                    onCommit: { newTitle, _ in
                        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            store.renameDocument(id: doc.id, newTitle: trimmed)
                        }
                        if renamingId == doc.id {
                            renamingId = nil
                        }
                    },
                    onCancel: { _ in
                        if renamingId == doc.id {
                            renamingId = nil
                        }
                    }
                )
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(doc.title)
                            .font(.system(size: 13.5 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(MindMapStudioPalette.primaryInk)
                            .lineLimit(1)

                        if doc.isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.orange)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(doc.structure.localizedName)
                            .font(.system(size: 11 * uiZoomScale))
                            .foregroundStyle(MindMapStudioPalette.tertiaryInk)

                        if doc.linkedStudyDocId != nil {
                            Label(L10n.t("精读", "Reader"), systemImage: "book.pages")
                                .font(.system(size: 10.5 * uiZoomScale, weight: .medium))
                                .foregroundStyle(accentColor)
                        } else if doc.linkedNoteId != nil {
                            Label(L10n.t("笔记", "Note"), systemImage: "doc.text")
                                .font(.system(size: 10.5 * uiZoomScale, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            if isHovered && renamingId != doc.id {
                HStack(spacing: 2) {
                    Button {
                        store.toggleFavorite(id: doc.id)
                    } label: {
                        Image(systemName: doc.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 11))
                            .foregroundStyle(doc.isFavorite ? Color.orange : MindMapStudioPalette.secondaryInk)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(doc.isFavorite ? L10n.t("取消收藏", "Unfavorite") : L10n.t("收藏", "Favorite"))

                    Button {
                        renameDraft = doc.title
                        renamingId = doc.id
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11))
                            .foregroundStyle(MindMapStudioPalette.secondaryInk)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .mindMapPointingHand()
                    .help(L10n.t("重命名", "Rename"))
                }
                .transition(.opacity)
            } else {
                Text("\(doc.nodes.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (isSelected ? accentColor.opacity(0.16) : MindMapStudioPalette.elevatedCardSurface),
                        in: Capsule()
                    )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isSelected ? accentColor.opacity(0.14) : (isHovered ? MindMapStudioPalette.hoverSurface : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(isSelected ? accentColor.opacity(0.34) : Color.clear, lineWidth: 0.8)
        )
        .animation(MindMapStudioMotion.microHover, value: isHovered)
        .contentShape(Rectangle())
        .onHover { hoveredDocId = $0 ? doc.id : (hoveredDocId == doc.id ? nil : hoveredDocId) }
        .mindMapPointingHand()
        .onTapGesture {
            guard renamingId != doc.id else { return }
            store.selectDocument(doc.id)
            onActivateStudio?()
        }
        .contextMenu {
            Button(doc.isFavorite ? L10n.t("取消星标收藏", "Remove Favorite") : L10n.t("加入星标收藏", "Add Favorite")) {
                store.toggleFavorite(id: doc.id)
            }
            Button(L10n.t("重命名…", "Rename…")) {
                renameDraft = doc.title
                renamingId = doc.id
            }
            Button(L10n.t("复制副本", "Duplicate")) {
                store.duplicateDocument(id: doc.id)
            }
            if let convertHandler = store.onConvertMindMapToDiagram {
                Divider()
                Button(L10n.t("一键编译为节点流图", "Convert to Node Flow")) {
                    convertHandler(doc)
                }
            }
            Divider()
            Menu(L10n.t("切换结构布局", "Change Structure")) {
                ForEach(MindMapStructure.allCases) { st in
                    Button(st.localizedName) {
                        store.selectDocument(doc.id)
                        store.setStructure(st)
                    }
                }
            }
            Menu(L10n.t("导出", "Export")) {
                ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                    Button(kind.title) {
                        store.selectDocument(doc.id)
                        store.presentExportPanel(kind: kind)
                    }
                }
            }
            Divider()
            Button(L10n.t("删除导图", "Delete Mind Map"), role: .destructive) {
                store.deleteDocument(id: doc.id)
            }
        }
    }

    // MARK: - 8 Built-In Templates Gallery

    private var templatesGallerySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(MindMapStudioMotion.snappySpring) {
                    isTemplatesExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isTemplatesExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Text(L10n.t("精选导图模板 (8)", "Curated Templates (8)"))
                        .font(.system(size: 11 * uiZoomScale, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .mindMapPointingHand()

            if isTemplatesExpanded {
                VStack(spacing: 4) {
                    ForEach(MindMapBuiltInTemplate.allCases) { tpl in
                        let isHovered = (hoveredTemplateId == tpl.id)
                        Button {
                            _ = store.createFromTemplate(tpl)
                            onActivateStudio?()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: tpl.icon)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(accentColor)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(tpl.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(MindMapStudioPalette.primaryInk)
                                        .lineLimit(1)
                                    Text(tpl.structure.localizedName)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(isHovered ? accentColor : MindMapStudioPalette.tertiaryInk)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                isHovered ? MindMapStudioPalette.hoverSurface : MindMapStudioPalette.elevatedCardSurface.opacity(0.70),
                                in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hoveredTemplateId = inside ? tpl.id : (hoveredTemplateId == tpl.id ? nil : hoveredTemplateId) }
                        .mindMapPointingHand()
                        .help(L10n.t("从模板创建「\(tpl.title)」", "Create from template \"\(tpl.title)\""))
                    }
                }
            }
        }
    }

    // MARK: - 1-Click Note -> MindMap Compiler

    private var compileFromNoteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(MindMapStudioMotion.snappySpring) {
                    isNoteCompilerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isNoteCompilerExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Text(L10n.t("从笔记一键生成导图", "Generate from Note"))
                        .font(.system(size: 11 * uiZoomScale, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .mindMapPointingHand()

            if isNoteCompilerExpanded {
                VStack(spacing: 3) {
                    ForEach(availableNotes.prefix(12)) { note in
                        let isHovered = (hoveredNoteId == note.id)
                        Button {
                            _ = store.createMindMapFromNote(note: note)
                            onActivateStudio?()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                                Text(note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(MindMapStudioPalette.primaryInk)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11))
                                    .foregroundStyle(accentColor)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(
                                isHovered ? MindMapStudioPalette.hoverSurface : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hoveredNoteId = inside ? note.id : (hoveredNoteId == note.id ? nil : hoveredNoteId) }
                        .mindMapPointingHand()
                        .help(L10n.t("将笔记大纲编译为思维导图", "Compile note outline into a Mind Map"))
                    }
                }
            }
        }
    }
}
