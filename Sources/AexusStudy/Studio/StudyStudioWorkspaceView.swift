import Foundation
import SwiftUI
import AppKit
import AexusCore

// MARK: - StudyStore Flashcard Cabin Convenience Extension

public extension StudyStore {
    func persistUpdatedFlashcard(_ updatedCard: StudyFlashcard) {
        if let repository, let saved = try? repository.saveFlashcard(updatedCard, preserveUpdatedAt: true) {
            if let idx = allFlashcards.firstIndex(where: { $0.id == saved.id }) {
                allFlashcards[idx] = saved
            } else {
                allFlashcards.append(saved)
            }
        } else if let idx = allFlashcards.firstIndex(where: { $0.id == updatedCard.id }) {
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

// MARK: - MarginNote Primary Split Study Studio Workspace View (.studyStudio Center Mode)

public struct StudyStudioWorkspaceView: View {
    @ObservedObject public var store: StudyStore
    public let accentColor: Color
    public let accentHex: String

    @State private var isDraggingSplitter: Bool = false
    @State private var dragStartRatio: Double? = nil
    @State private var isHoveringSplitter: Bool = false
    @State private var reviewScopeAllDocuments: Bool = false

    public init(
        store: StudyStore,
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        accentHex: String = StudyDesignTokens.defaultAccentHex
    ) {
        self.store = store
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    public var body: some View {
        VStack(spacing: 0) {
            studioTopHeaderBar
            readingProgressHairline

            if let doc = store.activeDocument {
                ZStack(alignment: .trailing) {
                    mainStageArea(for: doc)

                    if store.isInspectorVisible, let payload = store.inspectorPayloadForSelectedExcerpt {
                        HStack(spacing: 0) {
                            StudyHairlineDivider(axis: .vertical)
                            StudyCardInspectorDrawer(
                                card: payload,
                                accentColor: accentColor,
                                onCommitChanges: { updatedPayload in
                                    store.applyInspectorPayload(updatedPayload)
                                },
                                onJumpToSource: {
                                    if let sel = store.selectedExcerpt {
                                        store.jumpToExcerpt(sel)
                                    }
                                },
                                onGenerateClozeFlashcard: { clozeString in
                                    store.generateClozeFlashcard(for: payload.id, clozeSource: clozeString)
                                },
                                onSendToNote: {
                                    store.sendExcerptToNote(id: payload.id)
                                },
                                onOpenLinkedNote: store.onOpenLinkedNote,
                                onSendToMindMap: {
                                    store.sendSubtreeToMindMap(rootExcerptId: payload.id)
                                },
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
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .zIndex(10)
                    }
                }
                .overlay(alignment: .bottom) {
                    bottomFloatingOverlays
                }
            } else {
                emptyShelfHeroView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyDesignTokens.editorBackground)
        .onAppear {
            store.bootstrapIfNeeded()
        }
        .sheet(isPresented: $store.isExportSheetPresented) {
            StudyExportSheet(
                documentTitle: store.activeDocument?.title ?? "Study Notes",
                sourcePDFURL: store.activeDocument?.format == .pdf ? store.activeDocument?.fileURL : nil,
                rawExcerpts: store.excerpts,
                allNodes: store.treeNodeInputs,
                selectedRootIds: store.multiSelectedExcerptIds.isEmpty
                    ? (store.selectedExcerptId.map { [$0] } ?? [])
                    : Array(store.multiSelectedExcerptIds),
                flashcardItems: store.flashcardExportItemsForActiveDocument,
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
        .dropDestination(for: URL.self) { urls, _ in
            var importedAny = false
            for url in urls where url.isFileURL {
                if (try? store.importDocument(from: url, copyToLibrary: true)) != nil {
                    importedAny = true
                }
            }
            return importedAny
        }
    }

    // MARK: - Top Studio Chrome Header

    private var studioTopHeaderBar: some View {
        HStack(spacing: 10) {
            // Left: Document Picker & Page Progress
            HStack(spacing: 8) {
                Image(systemName: store.activeDocument?.format.systemImage ?? "book.pages")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accentColor)

                if store.documents.count > 1 {
                    Menu {
                        ForEach(store.documents) { doc in
                            Button {
                                store.selectDocument(doc.id)
                            } label: {
                                HStack {
                                    Text(doc.title)
                                    if doc.id == store.activeDocument?.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("导入新文献…") {
                            store.importDocumentPanel()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.activeDocument?.title ?? "选择精读文献")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(StudyDesignTokens.primaryText)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(StudyDesignTokens.secondaryText)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 240, alignment: .leading)
                } else {
                    Text(store.activeDocument?.title ?? "MarginNote 精读中心")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                        .lineLimit(1)
                        .frame(maxWidth: 240, alignment: .leading)
                }

                if let doc = store.activeDocument {
                    Text("P.\(doc.currentPage + 1)/\(doc.pageCount)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(StudyDesignTokens.secondarySurface, in: Capsule())
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }
            }

            Spacer(minLength: 6)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    layoutModeSegmentPill(showLabels: true)
                    if store.layoutMode != .readerOnly {
                        rightPaneSegmentPill(showLabels: true)
                    }
                }
                HStack(spacing: 6) {
                    layoutModeSegmentPill(showLabels: false)
                    if store.layoutMode != .readerOnly {
                        rightPaneSegmentPill(showLabels: false)
                    }
                }
            }

            Spacer(minLength: 6)

            // Right: Paper Tone, Send to MindMap, Card Inspector & Export
            if let doc = store.activeDocument {
                HStack(spacing: 2) {
                    ForEach(StudyPaperTone.allCases) { tone in
                        let isSelected = doc.paperTone == tone
                        Button {
                            store.updatePaperTone(tone)
                        } label: {
                            Image(systemName: tone.systemImage)
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(
                                    isSelected ? StudyDesignTokens.cardBackground : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                )
                                .foregroundStyle(isSelected ? accentColor : StudyDesignTokens.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                        .help("纸张色调：\(tone.displayName)")
                    }
                }
                .padding(2)
                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }

            Button {
                store.sendSubtreeToMindMap(rootExcerptId: nil)
            } label: {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .foregroundStyle(StudyDesignTokens.primaryText)
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("将精读摘录树同步至 XMind 思维导图工作台")

            Button {
                withAnimation(StudyDesignTokens.panelSpring) {
                    if store.selectedExcerptId == nil {
                        store.selectedExcerptId = store.excerpts.first?.id
                    }
                    store.isInspectorVisible.toggle()
                }
            } label: {
                Image(systemName: "sidebar.trailing")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(
                        store.isInspectorVisible ? StudyDesignTokens.selectedFill(accent: accentColor) : StudyDesignTokens.secondarySurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .foregroundStyle(store.isInspectorVisible ? accentColor : StudyDesignTokens.primaryText)
            }
            .buttonStyle(.plain)
            .disabled(store.excerpts.isEmpty)
            .studyPointingHand(!store.excerpts.isEmpty)
            .help("打开/收起右侧卡片批注详情抽屉")

            Button {
                store.isExportSheetPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("导出")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .foregroundStyle(StudyDesignTokens.accessibleAccentText(for: accentHex))
            }
            .buttonStyle(.plain)
            .studyPointingHand()
            .help("导出 Markdown 读书笔记、Anki TSV/CSV 制卡包、HTML/PDF 报告")
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(StudyDesignTokens.listBackground)
    }

    private func layoutModeSegmentPill(showLabels: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(StudyStudioLayoutMode.allCases) { mode in
                let active = store.layoutMode == mode
                Button {
                    withAnimation(StudyDesignTokens.panelSpring) {
                        store.layoutMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                        if showLabels {
                            Text(mode.displayName)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, showLabels ? 8.5 : 7)
                    .padding(.vertical, 4.5)
                    .background(
                        active ? StudyDesignTokens.cardBackground : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .foregroundStyle(active ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help(mode.displayName)
            }
        }
        .padding(2.5)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func rightPaneSegmentPill(showLabels: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(StudyRightPaneMode.allCases) { mode in
                let active = store.rightPaneMode == mode
                Button {
                    withAnimation(StudyDesignTokens.microSpring) {
                        store.rightPaneMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                        if showLabels {
                            Text(mode.displayName)
                                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        if mode == .flashcardReview && store.dueFlashcardCount > 0 {
                            Text("\(store.dueFlashcardCount)")
                                .font(.system(size: 10, weight: .bold))
                                .monospacedDigit()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(accentColor, in: Capsule())
                                .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                        }
                    }
                    .padding(.horizontal, showLabels ? 8.5 : 7)
                    .padding(.vertical, 4.5)
                    .background(
                        active ? StudyDesignTokens.cardBackground : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .foregroundStyle(active ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
                .help(mode.displayName)
            }
        }
        .padding(2.5)
        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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

    // MARK: - Split Stage Area

    private func mainStageArea(for doc: StudyDocument) -> some View {
        GeometryReader { geo in
            let totalWidth = max(1, geo.size.width)
            let clampedRatio = min(0.78, max(0.22, store.splitLeftRatio))
            let leftWidth = round(totalWidth * CGFloat(clampedRatio))

            HStack(spacing: 0) {
                if store.layoutMode != .boardOnly {
                    StudyDocumentReaderView(
                        document: doc,
                        excerpts: store.excerpts,
                        inkStrokes: store.inkStrokes,
                        selectedExcerptId: store.selectedExcerptId,
                        controller: store.readerController,
                        jumpRequest: store.pendingReaderJump,
                        snapshotDirectoryURL: store.snapshotsDirectoryURL,
                        accentColor: accentColor,
                        onCreateExcerpt: { draft in
                            store.handleReaderExcerptDraft(draft)
                        },
                        onSelectExcerpt: { excerpt in
                            store.selectedExcerptId = excerpt.id
                            withAnimation(StudyDesignTokens.panelSpring) {
                                store.isInspectorVisible = true
                            }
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
                            store.updateReadingPosition(currentPage: page, progress: progress)
                        },
                        onChangePaperTone: { tone in
                            store.updatePaperTone(tone)
                        }
                    )
                    .frame(width: store.layoutMode == .split ? leftWidth : totalWidth)
                }

                if store.layoutMode == .split {
                    splitDividerHandle(totalWidth: totalWidth)
                }

                if store.layoutMode != .readerOnly {
                    rightSynthesisPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func splitDividerHandle(totalWidth: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(StudyDesignTokens.hairlineDivider)
                .frame(width: 1)

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDraggingSplitter ? accentColor : (isHoveringSplitter ? StudyDesignTokens.secondaryText : StudyDesignTokens.tertiaryText.opacity(0.45)))
                .frame(width: 3.5, height: 34)

            if isDraggingSplitter {
                let leftPct = Int((store.splitLeftRatio * 100).rounded())
                Text("\(leftPct)% · \(100 - leftPct)%")
                    .font(.system(size: 10.5, weight: .bold))
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .offset(y: -32)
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
                    // Subtle golden-ratio & center magnetic snaps (38.2%, 50%, 61.8%) unless Option is held
                    if !NSEvent.modifierFlags.contains(.option) {
                        for snap in [0.382, 0.50, 0.618] where abs(proposed - snap) < 0.014 {
                            proposed = snap
                            break
                        }
                    }
                    store.splitLeftRatio = min(0.78, max(0.22, proposed))
                }
                .onEnded { _ in
                    dragStartRatio = nil
                    isDraggingSplitter = false
                }
        )
    }

    // MARK: - Right Synthesis Pane (Outline Tree / Card Board / FSRS Review Cabin)

    @ViewBuilder
    private var rightSynthesisPane: some View {
        switch store.rightPaneMode {
        case .outline:
            StudyOutlineTreeView(
                documentTitle: store.activeDocument?.title ?? "Study Notes",
                nodes: store.treeNodeInputs,
                selectedNodeId: $store.selectedExcerptId,
                multiSelectedIds: $store.multiSelectedExcerptIds,
                accentColor: accentColor,
                externalColorFilter: store.activeColorFilter,
                externalTagFilter: store.activeTagFilter,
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
                onRenameNode: { id, newTitle in
                    store.renameExcerpt(id: id, newTitle: newTitle)
                },
                onChangeColor: { id, colorHex in
                    store.changeExcerptColor(id: id, colorHex: colorHex)
                },
                onIndent: { id in
                    store.indentExcerpt(id: id)
                },
                onOutdent: { id in
                    store.outdentExcerpt(id: id)
                },
                onMoveSibling: { id, delta in
                    store.moveExcerptSibling(id: id, delta: delta)
                },
                onReparent: { draggedId, newParentId in
                    store.reparentExcerpt(draggedId: draggedId, newParentId: newParentId)
                },
                onMergeNodes: { ids in
                    store.mergeExcerpts(ids: ids)
                },
                onImportMarkdownOutline: { markdown, parentId in
                    store.importMarkdownOutline(markdown, parentId: parentId)
                },
                onCreateFlashcard: { id in
                    store.generateClozeFlashcard(for: id, clozeSource: nil)
                },
                onSendToNote: { id in
                    store.sendExcerptToNote(id: id)
                },
                onSendToMindMap: { id in
                    store.sendSubtreeToMindMap(rootExcerptId: id)
                },
                onDeleteNode: { id in
                    store.deleteExcerpt(id: id)
                }
            )

        case .cardBoard:
            StudyCardBoardView(
                nodes: store.treeNodeInputs,
                selectedNodeId: $store.selectedExcerptId,
                accentColor: accentColor,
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
                onReparent: { draggedId, newParentId in
                    store.reparentExcerpt(draggedId: draggedId, newParentId: newParentId)
                },
                onChangeColor: { id, hex in
                    store.changeExcerptColor(id: id, colorHex: hex)
                },
                onCreateFlashcard: { id in
                    store.generateClozeFlashcard(for: id, clozeSource: nil)
                },
                onSendAllToMindMap: {
                    store.sendSubtreeToMindMap(rootExcerptId: nil)
                }
            )

        case .flashcardReview:
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("复习范围")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    Picker("", selection: $reviewScopeAllDocuments) {
                        Text("当前文献 (\(store.activeDocumentFlashcards.count))").tag(false)
                        Text("全书架 (\(store.allFlashcards.count))").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(StudyDesignTokens.listBackground)

                StudyHairlineDivider(axis: .horizontal)

                StudyFlashcardReviewView(
                    flashcards: reviewScopeAllDocuments ? store.allFlashcards : store.activeDocumentFlashcards,
                    excerpts: store.excerpts,
                    documentTitle: store.activeDocument?.title,
                    accentColor: accentColor,
                    accentHex: accentHex,
                    onGradeCard: { _, _, updatedCard in
                        store.persistUpdatedFlashcard(updatedCard)
                    },
                    onUndoGrade: { restoredCard in
                        store.persistUpdatedFlashcard(restoredCard)
                    },
                    onGenerateFromExcerpts: {
                        _ = store.batchGenerateFlashcardsForActiveDocument()
                    },
                    onCreateCard: { front, back, cloze in
                        store.createManualFlashcard(front: front, back: back, clozeSource: cloze)
                    },
                    onDeleteCard: { cardId in
                        store.removeFlashcard(id: cardId)
                    },
                    onJumpToExcerpt: { excerptId in
                        store.jumpToExcerpt(id: excerptId)
                    }
                )
            }
        }
    }

    // MARK: - Overlays & Empty Hero

    private var bottomFloatingOverlays: some View {
        VStack(spacing: 8) {
            if let burst = store.recentExcerptFlyBurst {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(studyHex: burst.colorHex))
                        .frame(width: 8.5, height: 8.5)
                    Text("已摘录建卡：\(burst.label)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7.5)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.8))
                .shadow(color: Color.black.opacity(0.12), radius: 8, y: 3)
                .transition(.move(edge: .bottom).combined(with: .opacity))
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
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.8))
                .transition(.opacity)
            }
        }
        .padding(.bottom, 18)
        .allowsHitTesting(false)
    }

    private var emptyShelfHeroView: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(accentColor.opacity(0.14))
                    .frame(width: 68, height: 68)
                Image(systemName: "book.pages.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            Text("MarginNote 原生文献精读中心")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(StudyDesignTokens.primaryText)

            Text("导入 PDF、EPUB 或 Markdown 文献，开启「左屏划词/框选截图/压感手写 + 右屏大纲脑图 + FSRS 间隔重复闪卡」闭环精读体验。")
                .font(.system(size: 13))
                .foregroundStyle(StudyDesignTokens.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            HStack(spacing: 12) {
                Button {
                    store.importDocumentPanel()
                } label: {
                    Label("导入本地文献…", systemImage: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.contrastingForeground(forHex: accentHex))
                }
                .buttonStyle(.plain)
                .studyPointingHand()

                Button {
                    _ = store.createSampleStudyDocument()
                } label: {
                    Label("生成示例精读文献", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}
