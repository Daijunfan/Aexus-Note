import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - StudyStore Compatibility Extension (Preserved for Existing Unit Tests)

public extension StudyStore {
    func acceptFlashcardUpdate(_ updatedCard: StudyFlashcard) {
        if let idx = allFlashcards.firstIndex(where: { $0.id == updatedCard.id }) {
            allFlashcards[idx] = updatedCard
        } else {
            allFlashcards.append(updatedCard)
        }
    }

    func createManualFlashcard(front: String, back: String, clozeSource: String?) {
        let doc = activeDocument
        let deckName = doc?.title ?? "Default"
        let cleanCloze = clozeSource?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cards: [StudyFlashcard]
        if !cleanCloze.isEmpty {
            cards = ClozeParser.expandToFlashcards(
                text: cleanCloze,
                extraBack: back,
                documentId: doc?.id,
                excerptId: selectedExcerptId,
                deckName: deckName
            )
        } else {
            let trimmedFront = front.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedFront.isEmpty else { return }
            cards = [
                StudyFlashcard(
                    documentId: doc?.id,
                    excerptId: selectedExcerptId,
                    front: trimmedFront,
                    back: back.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? trimmedFront : back,
                    deckName: deckName
                )
            ]
        }
        guard !cards.isEmpty else { return }
        if let repository {
            try? repository.saveFlashcardsBatch(cards, preserveUpdatedAt: true)
            reloadFlashcards()
        } else {
            allFlashcards.append(contentsOf: cards)
        }
    }

    func removeFlashcard(id: UUID) {
        try? repository?.deleteFlashcard(id: id)
        allFlashcards.removeAll { $0.id == id }
    }
}

// MARK: - Super Reader + MarginNote Mind Map Workspace (Two Core Pillars Only — Single Calm Top Bar)

public struct StudyStudioWorkspaceView: View {
    @ObservedObject public var store: StudyStore
    public let accentColor: Color
    public let accentHex: String
    public let uiZoomScale: CGFloat

    @ObservedObject private var i18n = AexusLocalization.shared

    @State private var isDraggingSplitter: Bool = false
    @State private var dragStartRatio: Double? = nil
    @State private var isHoveringSplitter: Bool = false
    @State private var isAppearancePopoverPresented: Bool = false
    @State private var isDropTargeted: Bool = false

    public init(
        store: StudyStore,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex,
        uiZoomScale: CGFloat = 1.0
    ) {
        self.store = store
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.uiZoomScale = uiZoomScale
    }

    public var body: some View {
        let _ = i18n.isEnglish
        GeometryReader { geometry in
            let dockInspector = geometry.size.width >= 980

            VStack(spacing: 0) {
                if let document = store.activeDocument {
                    singleCalmTopBar(document: document, stageWidth: geometry.size.width)
                    readingProgressHairline
                }

                HStack(spacing: 0) {
                    Group {
                        if let document = store.activeDocument {
                            mainStageArea(for: document, totalWidth: geometry.size.width)
                        } else {
                            emptyShelfHeroView
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .trailing) {
                        if !dockInspector, store.isInspectorVisible, let payload = store.inspectorPayloadForSelectedExcerpt {
                            studyInspectorDrawerView(payload: payload)
                                .frame(maxWidth: min(320, geometry.size.width))
                                .shadow(color: .black.opacity(0.14), radius: 12, x: -4)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }

                    if dockInspector, store.isInspectorVisible, let payload = store.inspectorPayloadForSelectedExcerpt {
                        StudyHairlineDivider(axis: .vertical)
                        studyInspectorDrawerView(payload: payload)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .clipped()
                .overlay(alignment: .bottomTrailing) { bottomToastOverlays }
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                            .background(accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                Label(L10n.t("松开以导入文件或网页到阅读器", "Drop files or web URLs to import"), systemImage: "arrow.down.doc.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .foregroundStyle(accentColor)
                            }
                            .padding(12)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.editorBackground)
        .onAppear { store.bootstrapIfNeeded() }
        .sheet(isPresented: $store.isExportSheetPresented) {
            StudyExportSheet(
                documentTitle: store.activeDocument?.title ?? L10n.t("阅读笔记", "Study Notes"),
                sourcePDFURL: store.activeDocument?.format == .pdf ? store.activeDocument?.fileURL : nil,
                rawExcerpts: store.excerpts,
                allNodes: store.treeNodeInputs,
                selectedRootIds: store.multiSelectedExcerptIds.isEmpty
                    ? (store.selectedExcerptId.map { [$0] } ?? [])
                    : Array(store.multiSelectedExcerptIds),
                flashcardItems: [],
                accentColor: accentColor,
                onSendAllToMindMap: {
                    store.sendSubtreeToMindMap(rootExcerptId: nil)
                },
                onSendSelectedToNote: store.selectedExcerptId != nil ? {
                    if let id = store.selectedExcerptId {
                        store.sendExcerptToNote(id: id)
                    }
                } : nil,
                onClose: {
                    store.isExportSheetPresented = false
                }
            )
        }
        .sheet(isPresented: $store.isWebImportSheetPresented) {
            StudyWebImportSheet(
                accentColor: accentColor,
                onImportURL: { urlStr, title in
                    _ = try await store.importWebPage(urlString: urlStr, customTitle: title)
                },
                onImportRawHTML: { html, title, source in
                    _ = try await store.importRawHTML(html: html, title: title, sourceURL: source)
                },
                onImportLocalHTMLFile: { url in
                    _ = try store.importDocument(from: url, copyToLibrary: true)
                },
                onClose: {
                    store.isWebImportSheetPresented = false
                }
            )
        }
        .dropDestination(for: URL.self) { urls, _ in
            isDropTargeted = false
            return store.importDroppedURLs(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    // MARK: - Single Calm 42pt Top Bar (Reading · Split · Mind Map — Zero Clutter!)

    private func singleCalmTopBar(document: StudyDocument, stageWidth: CGFloat) -> some View {
        let allowSplit = stageWidth >= 520
        let isWideBalanced = stageWidth >= 760
        let readerVisible = store.layoutMode == .readerOnly || (store.layoutMode == .split && (allowSplit || store.compactShowsReader))
        let isReadSelected = store.layoutMode == .readerOnly || (!allowSplit && store.layoutMode == .split && store.compactShowsReader)
        let isSplitSelected = allowSplit && store.layoutMode == .split
        let isMapSelected = store.layoutMode == .boardOnly || (!allowSplit && store.layoutMode == .split && !store.compactShowsReader)

        return HStack(spacing: isWideBalanced ? 10 : 6) {
            // Left: Optional TOC/Pages drawer toggle + crisp document identity
            HStack(spacing: 6) {
                if readerVisible && document.format != .image {
                    topBarIconButton(
                        icon: "sidebar.leading",
                        selected: store.readerController.isDrawerVisible,
                        help: L10n.t("目录、缩略图与书签", "Contents, Pages & Bookmarks")
                    ) {
                        withAnimation(StudyDesignTokens.panelSpring) {
                            store.readerController.toggleDrawer()
                        }
                    }
                }

                Image(systemName: document.format.systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudyDesignTokens.formatTint(for: document.format))

                Text(document.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(0)
                    .help(document.title)

                if stageWidth >= 820, let domain = document.sourceDomain {
                    Button {
                        if let raw = document.sourceURL, let url = URL(string: raw) {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Text(domain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(StudyDesignTokens.tertiaryText)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(StudyDesignTokens.secondarySurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(L10n.t("在浏览器中打开原网页", "Open Original Page"))
                    .studyPointingHand()
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()

            // Center: Strictly Two Pillars — Read | Split | Mind Map (ViewThatFits preserves labels cleanly at 960x640)
            ViewThatFits(in: .horizontal) {
                modeSwitcherBar(
                    allowSplit: allowSplit,
                    readTitle: L10n.t("阅读", "Read"),
                    splitTitle: L10n.t("双栏", "Split"),
                    mapTitle: L10n.t("思维导图", "Mind Map"),
                    iconsOnly: false,
                    isReadSelected: isReadSelected,
                    isSplitSelected: isSplitSelected,
                    isMapSelected: isMapSelected
                )
                modeSwitcherBar(
                    allowSplit: allowSplit,
                    readTitle: L10n.t("阅读", "Read"),
                    splitTitle: L10n.t("双栏", "Split"),
                    mapTitle: L10n.t("导图", "Map"),
                    iconsOnly: false,
                    isReadSelected: isReadSelected,
                    isSplitSelected: isSplitSelected,
                    isMapSelected: isMapSelected
                )
                modeSwitcherBar(
                    allowSplit: allowSplit,
                    readTitle: L10n.t("阅读", "Read"),
                    splitTitle: L10n.t("双栏", "Split"),
                    mapTitle: L10n.t("思维导图", "Mind Map"),
                    iconsOnly: true,
                    isReadSelected: isReadSelected,
                    isSplitSelected: isSplitSelected,
                    isMapSelected: isMapSelected
                )
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(2)

            // Right: Essential calm controls only (Find, locale-invariant Aa, More ⋯)
            HStack(spacing: 4) {
                if readerVisible && document.format != .image {
                    topBarIconButton(
                        icon: "magnifyingglass",
                        selected: store.readerController.isSearchBarVisible,
                        help: L10n.t("在文档中查找 (⌘F)", "Find in Document (⌘F)")
                    ) {
                        store.readerController.toggleSearch()
                    }
                    .keyboardShortcut("f", modifiers: [.command])

                    Button { isAppearancePopoverPresented.toggle() } label: {
                        Text("Aa")
                            .font(.system(size: 13, weight: .semibold, design: .serif))
                            .frame(width: 28, height: 27)
                            .foregroundStyle(isAppearancePopoverPresented ? accentColor : StudyDesignTokens.secondaryText)
                            .background(
                                isAppearancePopoverPresented ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: !isAppearancePopoverPresented))
                    .studyPointingHand()
                    .accessibilityLabel(L10n.t("阅读外观与排版", "Reading Appearance"))
                    .help(L10n.t("阅读外观与排版", "Reading Appearance"))
                    .popover(isPresented: $isAppearancePopoverPresented, arrowEdge: .bottom) {
                        StudyReadingAppearancePopover(
                            document: document,
                            controller: store.readerController,
                            accentColor: accentColor,
                            onSelectPaperTone: store.updatePaperTone
                        )
                    }
                }

                documentMoreMenu(document)
            }
            .fixedSize(horizontal: !isWideBalanced, vertical: false)
            .frame(maxWidth: isWideBalanced ? .infinity : nil, alignment: .trailing)
            .layoutPriority(isWideBalanced ? 0 : 1)
        }
        .padding(.horizontal, isWideBalanced ? 14 : 10)
        .frame(height: 42)
        .background(StudyDesignTokens.listBackground)
    }

    private func modeSwitcherBar(
        allowSplit: Bool,
        readTitle: String,
        splitTitle: String,
        mapTitle: String,
        iconsOnly: Bool,
        isReadSelected: Bool,
        isSplitSelected: Bool,
        isMapSelected: Bool
    ) -> some View {
        HStack(spacing: 2) {
            modePill(readTitle, icon: "doc.text", selected: isReadSelected, iconsOnly: iconsOnly) {
                if !allowSplit {
                    store.compactShowsReader = true
                    store.layoutMode = .split
                } else {
                    store.layoutMode = .readerOnly
                }
            }
            if allowSplit {
                modePill(splitTitle, icon: "rectangle.split.2x1", selected: isSplitSelected, iconsOnly: iconsOnly) {
                    store.layoutMode = .split
                    store.rightPaneMode = .cardBoard
                }
            }
            modePill(mapTitle, icon: "point.3.connected.trianglepath.dotted", selected: isMapSelected, iconsOnly: iconsOnly) {
                if !allowSplit {
                    store.compactShowsReader = false
                    store.layoutMode = .split
                } else {
                    store.layoutMode = .boardOnly
                    store.rightPaneMode = .cardBoard
                }
            }
        }
        .padding(2.5)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func modePill(_ title: String, icon: String, selected: Bool, iconsOnly: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(StudyDesignTokens.microSpring, action)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                if !iconsOnly {
                    Text(title)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                }
            }
            .fixedSize()
            .padding(.horizontal, iconsOnly ? 8 : 9)
            .frame(height: 25)
            .foregroundStyle(selected ? accentColor : StudyDesignTokens.secondaryText)
            .background(selected ? StudyDesignTokens.cardBackground : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: selected ? Color.black.opacity(0.05) : .clear, radius: 1.5, y: 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .studyPointingHand()
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private func topBarIconButton(icon: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 27, height: 27)
                .foregroundStyle(selected ? accentColor : StudyDesignTokens.secondaryText)
                .background(selected ? StudyDesignTokens.selectedFill(accent: accentColor) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(AexusTactileButtonStyle(cornerRadius: 6, showHoverBackground: !selected))
        .studyPointingHand()
        .help(help)
    }

    private func documentMoreMenu(_ document: StudyDocument) -> some View {
        Menu {
            if store.selectedExcerptId != nil {
                Button(
                    store.isInspectorVisible ? L10n.t("收起卡片详情", "Hide Card Details") : L10n.t("显示卡片详情", "Show Card Details"),
                    systemImage: "sidebar.trailing"
                ) {
                    withAnimation(StudyDesignTokens.panelSpring) { store.isInspectorVisible.toggle() }
                }
                Divider()
            }

            if let sourceURL = document.sourceURL ?? document.metadata.sourceURL, let url = URL(string: sourceURL) {
                Button(L10n.t("在浏览器中打开原网页", "Open Original Web Page"), systemImage: "safari") {
                    NSWorkspace.shared.open(url)
                }
                Button(L10n.t("刷新离线网页快照", "Refresh Offline Snapshot"), systemImage: "arrow.clockwise") {
                    Task { await store.refreshActiveWebDocument() }
                }
                Divider()
            }

            if let noteId = document.linkedNoteId, let openNote = store.onOpenLinkedNote {
                Button(L10n.t("打开来源笔记", "Open Linked Note"), systemImage: "note.text") { openNote(noteId) }
            }

            Button(
                document.linkedMindmapId != nil ? L10n.t("在 Pad 思维导图中打开", "Open in Pad Mind Map") : L10n.t("推送至 Pad 思维导图", "Send to Pad Mind Map"),
                systemImage: "arrow.triangle.branch"
            ) {
                if let mapId = document.linkedMindmapId, let openMap = store.onOpenLinkedMindMap {
                    openMap(mapId)
                } else {
                    store.sendSubtreeToMindMap()
                }
            }
            .disabled(document.linkedMindmapId == nil && store.excerpts.isEmpty)

            Divider()

            Button(L10n.t("导入本地文件…", "Import Local Files…"), systemImage: "doc.badge.plus") {
                store.importDocumentPanel()
            }
            Button(L10n.t("导入网页…", "Import Web Page…"), systemImage: "globe") {
                store.presentWebImportSheet()
            }

            Divider()

            Button(L10n.t("导出阅读笔记…", "Export Notes…"), systemImage: "square.and.arrow.up") {
                store.isExportSheetPresented = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .frame(width: 27, height: 27)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.t("更多操作", "More Actions"))
        .help(L10n.t("更多操作", "More Actions"))
    }

    private var readingProgressHairline: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(StudyDesignTokens.hairlineDivider)
                if let doc = store.activeDocument {
                    Rectangle()
                        .fill(accentColor)
                        .frame(width: geo.size.width * CGFloat(doc.clampedProgress))
                        .animation(.easeOut(duration: 0.18), value: doc.clampedProgress)
                }
            }
        }
        .frame(height: 1.5)
    }

    private func studyInspectorDrawerView(payload: StudyInspectorCardPayload) -> some View {
        StudyCardInspectorDrawer(
            card: payload,
            accentColor: accentColor,
            onCommitChanges: { updatedPayload in
                store.applyInspectorPayload(updatedPayload)
            },
            onJumpToSource: {
                store.isInspectorVisible = false
                store.jumpToExcerpt(id: payload.id)
            },
            onGenerateClozeFlashcard: { _ in },
            onSendToNote: {
                store.sendExcerptToNote(id: payload.id)
            },
            onOpenLinkedNote: store.onOpenLinkedNote,
            onSendToMindMap: { store.openMindMapTopic(for: payload.id) },
            onDeleteCard: {
                store.deleteExcerpt(id: payload.id)
            },
            onClose: {
                withAnimation(StudyDesignTokens.panelSpring) {
                    store.isInspectorVisible = false
                }
            }
        )
    }

    // MARK: - Split Stage Area (Strictly Reader + Mind Map Only)

    private func mainStageArea(for document: StudyDocument, totalWidth: CGFloat) -> some View {
        let width = max(1, totalWidth)
        let minimumPaneWidth: CGFloat = width < 680 ? 240 : 285
        let dividerWidth: CGFloat = 9
        let split = store.layoutMode == .split && width >= 520
        let showReader = split || store.layoutMode == .readerOnly
            || (store.layoutMode == .split && store.compactShowsReader)
        let showMindMap = split || !showReader
        let leftWidth = min(width - minimumPaneWidth - dividerWidth,
                            max(minimumPaneWidth, round(width * CGFloat(store.splitLeftRatio))))

        return HStack(spacing: 0) {
            if showReader {
                studyReaderPane(for: document)
                    .frame(width: split ? leftWidth : width)
            }
            if split {
                splitDividerHandle(totalWidth: width)
            }
            if showMindMap {
                mindMapCanvasPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func studyReaderPane(for doc: StudyDocument) -> some View {
        StudyDocumentReaderView(
            document: doc,
            excerpts: store.excerpts,
            inkStrokes: store.inkStrokes,
            selectedExcerptId: store.selectedExcerptId,
            controller: store.readerController,
            jumpRequest: store.pendingReaderJump,
            onApplyJumpRequest: store.finishReaderJump,
            snapshotDirectoryURL: store.snapshotsDirectoryURL,
            accentColor: accentColor,
            accentHex: accentHex,
            onCreateExcerpt: { draft in
                store.handleReaderExcerptDraft(draft)
            },
            onSelectExcerpt: { excerpt in
                store.focusExcerpt(excerpt)
            },
            onDeleteExcerpt: { excerptId in
                store.deleteExcerpt(id: excerptId)
            },
            onAddInkStroke: { stroke in
                store.addInkStroke(stroke)
            },
            onDeleteInkStroke: { strokeId in
                store.deleteInkStroke(id: strokeId)
            },
            onClearPageInkStrokes: { pageIndex in
                store.clearPageInkStrokes(pageIndex: pageIndex)
            },
            onUpdateReadingPosition: { page, progress in
                store.updateReadingPosition(
                    currentPage: page, progress: progress, documentId: doc.id,
                    pageCount: store.readerController.totalPageCount
                )
            },
            onChangePaperTone: store.updatePaperTone,
            onBookmarkChange: { bookmark, remove in
                store.updateBookmark(bookmark, remove: remove, documentId: doc.id)
            }
        )
    }

    private var mindMapCanvasPane: some View {
        StudyCardBoardView(
            nodes: store.treeNodeInputs,
            selectedNodeId: $store.selectedExcerptId,
            accentColor: accentColor,
            zoomScale: $store.boardZoomScale,
            onSelectNode: { id in
                store.selectedExcerptId = id
            },
            onOpenInspector: { id in
                store.selectedExcerptId = id
                withAnimation(StudyDesignTokens.panelSpring) {
                    store.isInspectorVisible = true
                }
            },
            onJumpToSource: { id in
                store.jumpToExcerpt(id: id)
            },
            onToggleCollapse: { id in
                store.toggleExcerptCollapse(id: id)
            },
            onAddCard: { parentId in
                _ = store.createFreeExcerptCard(parentId: parentId)
            },
            onAddSibling: { siblingOfId in
                _ = store.createSiblingCard(of: siblingOfId)
            },
            onInlineEdit: { id, newTitle, newComment in
                store.updateExcerptInline(id: id, title: newTitle, comment: newComment)
            },
            onReparent: { draggedId, newParentId in
                store.reparentExcerpt(draggedId: draggedId, newParentId: newParentId)
            },
            onChangeColor: { id, hex in
                store.changeExcerptColor(id: id, colorHex: hex)
            },
            onCreateFlashcard: { _ in },
            onSendToNote: { id in
                store.sendExcerptToNote(id: id)
            },
            onSendToMindMap: { id in
                store.openMindMapTopic(for: id)
            },
            onDeleteNode: { id in
                store.deleteExcerpt(id: id)
            },
            onSendAllToMindMap: {
                store.sendSubtreeToMindMap(rootExcerptId: nil)
            }
        )
    }

    // MARK: - Smooth Split-Pane Divider Handle

    private func splitDividerHandle(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(isHoveringSplitter || isDraggingSplitter ? accentColor.opacity(0.32) : StudyDesignTokens.hairlineDivider)
                .frame(width: isHoveringSplitter || isDraggingSplitter ? 1.5 : 0.75)

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDraggingSplitter ? accentColor : (isHoveringSplitter ? StudyDesignTokens.secondaryText : StudyDesignTokens.tertiaryText.opacity(0.32)))
                .frame(width: 3, height: isHoveringSplitter || isDraggingSplitter ? 40 : 28)
                .animation(StudyDesignTokens.hoverAnimation, value: isHoveringSplitter)

            if isDraggingSplitter {
                let leftPct = Int((store.splitLeftRatio * 100).rounded())
                Text("\(leftPct)% · \(100 - leftPct)%")
                    .font(.system(size: 10.5, weight: .bold))
                    .monospacedDigit()
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.6))
                    .offset(y: -34)
            }
        }
        .frame(width: 9)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHoveringSplitter {
                NSCursor.resizeLeftRight.push()
            } else if !hovering && isHoveringSplitter {
                NSCursor.pop()
            }
            isHoveringSplitter = hovering
        }
        .onDisappear {
            if isHoveringSplitter {
                NSCursor.pop()
                isHoveringSplitter = false
            }
        }
        .onTapGesture(count: 2) {
            withAnimation(StudyDesignTokens.microSpring) {
                store.splitLeftRatio = 0.50
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if dragStartRatio == nil {
                        dragStartRatio = store.splitLeftRatio
                        isDraggingSplitter = true
                    }
                    let base = dragStartRatio ?? store.splitLeftRatio
                    var proposed = base + Double(value.translation.width / max(1, totalWidth))
                    if !NSEvent.modifierFlags.contains(.option) {
                        for snap in [0.382, 0.50, 0.618] where abs(proposed - snap) < 0.014 {
                            proposed = snap
                            break
                        }
                    }
                    store.splitLeftRatio = min(0.76, max(0.24, proposed))
                }
                .onEnded { _ in
                    dragStartRatio = nil
                    isDraggingSplitter = false
                }
        )
    }

    // MARK: - Quiet Toast Overlays & Calm Empty Hero

    private var bottomToastOverlays: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let burst = store.recentExcerptFlyBurst {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(studyHex: burst.colorHex))
                        .frame(width: 8, height: 8)
                    Text(L10n.t("已摘录到思维导图：\(burst.label)", "Added to Mind Map: \(burst.label)"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.75))
                .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
                .transition(.scale(scale: 0.94, anchor: .bottomTrailing).combined(with: .opacity))
            }

            if let msg = store.statusMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text(msg)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(AexusTokens.glassBorder, lineWidth: 0.75))
                .shadow(color: Color.black.opacity(0.08), radius: 7, y: 2)
                .transition(.opacity)
            }
        }
        .padding(.trailing, 18)
        .padding(.bottom, 18)
        .allowsHitTesting(false)
    }

    private var emptyShelfHeroView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.11))
                    .frame(width: 60, height: 60)
                Image(systemName: "book.pages")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(accentColor)
            }

            VStack(spacing: 6) {
                Text(L10n.t("超级阅读器与思维导图", "Super Reader & Mind Map"))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.primaryText)

                Text(L10n.t(
                    "拖入 PDF、EPUB、网页链接、HTML、Markdown、Word/RTF、代码或图片，边读边建构思维导图。",
                    "Drop PDF, EPUB, Web URLs, HTML, Markdown, Word/RTF, Code, or Images to read and build Mind Maps side by side."
                ))
                .font(.system(size: 13))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 420)
            }

            HStack(spacing: 10) {
                Button(action: store.importDocumentPanel) {
                    Label(L10n.t("导入本地文件…", "Import Local Files…"), systemImage: "doc.badge.plus")
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8.5))
                .studyPointingHand()

                Button(action: store.presentWebImportSheet) {
                    Label(L10n.t("导入网页…", "Import Web Page…"), systemImage: "globe")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8.5))
                .studyPointingHand()

                Button { _ = store.createBlankMindMapStudyDoc() } label: {
                    Label(L10n.t("新建思维导图", "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 8.5))
                .studyPointingHand()
            }

            Button(L10n.t("添加示例文献快速体验", "Try with Sample Document")) {
                _ = store.createSampleStudyDocument()
            }
            .buttonStyle(.link)
            .font(.system(size: 12))
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

// MARK: - Consolidated `Aa` Reading Appearance Popover (100% Bilingual)

private struct StudyReadingAppearancePopover: View {
    let document: StudyDocument
    @ObservedObject var controller: StudyReaderController
    let accentColor: Color
    let onSelectPaperTone: (StudyPaperTone) -> Void
    @ObservedObject private var i18n = AexusLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    private var effectiveSelectedTone: StudyPaperTone {
        if document.paperTone == .paper && colorScheme == .dark && !controller.hasExplicitPaperToneOverride {
            return .dark
        }
        return document.paperTone
    }

    var body: some View {
        let _ = i18n.isEnglish
        VStack(alignment: .leading, spacing: 13) {
            // 1. Paper Tone Preview Cards
            VStack(alignment: .leading, spacing: 7) {
                Text(L10n.t("阅读纸张主题", "Reading Theme"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)

                HStack(spacing: 8) {
                    ForEach(StudyPaperTone.allCases) { tone in
                        let pal = StudyPaperTonePalette.palette(for: tone)
                        let isSelected = effectiveSelectedTone == tone
                        Button {
                            controller.hasExplicitPaperToneOverride = true
                            onSelectPaperTone(tone)
                        } label: {
                            paperToneCard(palette: pal, isSelected: isSelected)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 9, showHoverBackground: false))
                        .studyPointingHand()
                    }
                }
            }

            StudyHairlineDivider(axis: .horizontal)

            // 2. Zoom / Font Scale Controls
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(document.format == .pdf ? L10n.t("页面缩放", "Page Zoom") : L10n.t("阅读字号", "Text Size"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    Spacer()
                    Button { controller.resetZoom() } label: {
                        Text("\(Int((controller.zoomScale * 100).rounded()))% \(L10n.t("重置", "Reset"))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                HStack(spacing: 8) {
                    Button { controller.zoomOut() } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 24)
                            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: false))
                    .studyPointingHand()

                    Slider(
                        value: Binding(
                            get: { Double(controller.zoomScale) },
                            set: { controller.setZoom(CGFloat($0)) }
                        ),
                        in: 0.65...2.20,
                        step: 0.05
                    )
                    .tint(accentColor)

                    Button { controller.zoomIn() } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 24)
                            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: false))
                    .studyPointingHand()
                }
            }

            // 3. PDF Layout & Rotation
            if document.format == .pdf {
                StudyHairlineDivider(axis: .horizontal)

                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("PDF 版式", "PDF Layout"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)

                    HStack(spacing: 6) {
                        ForEach(StudyReaderPageLayout.allCases) { layout in
                            let isSelected = controller.pageLayout == layout
                            Button { controller.pageLayout = layout } label: {
                                Label(layout.title, systemImage: layout.systemImage)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        isSelected ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.primaryText)
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                            .studyPointingHand()
                        }
                    }

                    HStack(spacing: 6) {
                        Button { controller.toggleCompareSplit() } label: {
                            Label(L10n.t("双页对照", "Compare Page"), systemImage: "rectangle.split.2x1")
                                .font(.system(size: 11.5, weight: controller.isCompareSplitVisible ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(
                                    controller.isCompareSplitVisible ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .foregroundStyle(controller.isCompareSplitVisible ? accentColor : StudyDesignTokens.primaryText)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                        .studyPointingHand()

                        Button { controller.rotateClockwise() } label: {
                            Label(L10n.t("旋转 90°", "Rotate 90°"), systemImage: "rotate.right")
                                .font(.system(size: 11.5, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5.5)
                                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: 7, showHoverBackground: false))
                        .studyPointingHand()
                    }
                }
            }

            StudyHairlineDivider(axis: .horizontal)

            // 4. Annotation Layer Visibility
            VStack(alignment: .leading, spacing: 7) {
                Toggle(L10n.t("显示正文高亮与摘录框", "Show Highlights & Crops"), isOn: $controller.showHighlights)
                    .font(.system(size: 12))
                if document.format == .pdf {
                    Toggle(L10n.t("显示页边批注提示", "Show Margin Notes"), isOn: $controller.showMarginNotes)
                        .font(.system(size: 12))
                }
            }
        }
        .padding(14)
        .frame(width: 286)
    }

    private func paperToneCard(palette: StudyPaperTonePalette, isSelected: Bool) -> some View {
        VStack(spacing: 5) {
            Text("Aa")
                .font(.system(size: 15, weight: .semibold, design: .serif))
                .foregroundStyle(palette.foregroundColor)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(palette.backgroundColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(isSelected ? accentColor : palette.borderColor, lineWidth: isSelected ? 1.8 : 0.8)
                )

            Text(palette.localizedName)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }
}
