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

    @State private var filterText: String = ""
    @State private var isTemplatesExpanded: Bool = false
    @State private var isNoteCompilerExpanded: Bool = false
    @State private var renamingId: UUID? = nil
    @State private var renameDraft: String = ""
    @State private var hoveredDocId: UUID? = nil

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
        self.uiZoomScale = max(1.0, min(1.3, uiZoomScale))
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
        VStack(spacing: 0) {
            headerSection
            Divider().opacity(0.45)
            searchAndQuickActionsSection
            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !favoriteDocs.isEmpty {
                        documentListSection(title: "FAVORITES", docs: favoriteDocs)
                    }

                    documentListSection(
                        title: "MIND MAPS (\(filteredDocuments.count))",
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

            Text("Mind Maps")
                .font(.system(size: 15 * uiZoomScale, weight: .bold))
                .foregroundStyle(MindMapStudioPalette.primaryInk)

            Spacer()

            Button {
                store.presentImportPanel()
                onActivateStudio?()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 13 * uiZoomScale, weight: .medium))
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .background(MindMapStudioPalette.hoverSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Import .xmind, .opml or Markdown Outline")

            Button {
                _ = store.createNewDocument()
                onActivateStudio?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("New")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(accentColor.opacity(0.16), in: Capsule())
                .foregroundStyle(accentColor)
            }
            .buttonStyle(.plain)
            .help("Create New Standalone Mind Map")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var searchAndQuickActionsSection: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MindMapStudioPalette.tertiaryInk)

            TextField("Filter mind maps or topics…", text: $filterText)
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
                Text("No mind maps match your filter.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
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
                .font(.system(size: 13.5 * uiZoomScale, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                .frame(width: 20)

            if renamingId == doc.id {
                TextField("Title", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5 * uiZoomScale, weight: .medium))
                    .onSubmit {
                        store.renameDocument(id: doc.id, newTitle: renameDraft)
                        renamingId = nil
                    }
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
                        Text(doc.structure.displayName)
                            .font(.system(size: 11))
                            .foregroundStyle(MindMapStudioPalette.tertiaryInk)

                        if doc.linkedStudyDocId != nil {
                            Label("Study", systemImage: "book.pages")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accentColor)
                        } else if doc.linkedNoteId != nil {
                            Label("Note", systemImage: "doc.text")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            Text("\(doc.nodes.count)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? accentColor : MindMapStudioPalette.secondaryInk)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    (isSelected ? accentColor.opacity(0.16) : MindMapStudioPalette.elevatedCardSurface),
                    in: Capsule()
                )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? accentColor.opacity(0.14) : (isHovered ? MindMapStudioPalette.hoverSurface : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? accentColor.opacity(0.32) : Color.clear, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onHover { hoveredDocId = $0 ? doc.id : (hoveredDocId == doc.id ? nil : hoveredDocId) }
        .onTapGesture {
            store.selectDocument(doc.id)
            onActivateStudio?()
        }
        .contextMenu {
            Button(doc.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                store.toggleFavorite(id: doc.id)
            }
            Button("Rename…") {
                renameDraft = doc.title
                renamingId = doc.id
            }
            Button("Duplicate") {
                store.duplicateDocument(id: doc.id)
            }
            Divider()
            Menu("Switch Structure") {
                ForEach(MindMapStructure.allCases) { st in
                    Button(st.displayName) {
                        store.selectDocument(doc.id)
                        store.setStructure(st)
                    }
                }
            }
            Menu("Export") {
                ForEach(MindMapStudioStore.ExportKind.allCases) { kind in
                    Button(kind.title) {
                        store.selectDocument(doc.id)
                        store.presentExportPanel(kind: kind)
                    }
                }
            }
            Divider()
            Button("Delete Mind Map", role: .destructive) {
                store.deleteDocument(id: doc.id)
            }
        }
    }

    // MARK: - 8 Built-In Templates Gallery

    private var templatesGallerySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isTemplatesExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isTemplatesExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Text("XMIND PRO TEMPLATES (8)")
                        .font(.system(size: 11 * uiZoomScale, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isTemplatesExpanded {
                VStack(spacing: 4) {
                    ForEach(MindMapBuiltInTemplate.allCases) { tpl in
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
                                    Text(tpl.structure.displayName)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(MindMapStudioPalette.elevatedCardSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 1-Click Note -> MindMap Compiler

    private var compileFromNoteSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isNoteCompilerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isNoteCompilerExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Text("COMPILE FROM NOTE")
                        .font(.system(size: 11 * uiZoomScale, weight: .bold))
                        .foregroundStyle(MindMapStudioPalette.tertiaryInk)
                    Spacer()
                }
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isNoteCompilerExpanded {
                VStack(spacing: 3) {
                    ForEach(availableNotes.prefix(12)) { note in
                        Button {
                            _ = store.createMindMapFromNote(note: note)
                            onActivateStudio?()
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MindMapStudioPalette.secondaryInk)
                                Text(note.title.isEmpty ? "Untitled Note" : note.title)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(MindMapStudioPalette.primaryInk)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11))
                                    .foregroundStyle(accentColor)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
