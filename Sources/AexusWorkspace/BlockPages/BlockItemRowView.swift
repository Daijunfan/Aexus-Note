import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

internal struct BlockItemRowView: View {
    let block: PageBlock
    let numberedIndex: Int
    var isInsideColumn: Bool = false
    let callbacks: BlockTreeEditingCallbacks
    @Binding var focusedBlockId: UUID?
    let activeSlashAnchorId: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isTextFieldFocused: Bool
    @State private var isHovered = false
    @State private var isCalloutIconPickerOpen = false
    @State private var isCopiedCodeFeedback = false
    @State private var isEditingEquationSource = false
    @State private var cachedSyncedRefs: [SyncedBlockReference] = []

    private var zoomScale: CGFloat { min(1.4, max(0.8, callbacks.uiZoomScale)) }
    private var baseBodySize: CGFloat { (callbacks.isSmallText ? 14.0 : 16.0) * zoomScale }
    var body: some View { addressableBlock(block.id) { row } }

    private var row: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                if !callbacks.isReadOnly && !isInsideColumn { leftGutterHandles.padding(.top, topHandleOffset) }
                blockBodyContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, CGFloat(block.indentLevel) * 24)
                    .padding(.horizontal, block.colorTone != .default && block.type != .callout ? 10 : 2)
                    .padding(.vertical, block.colorTone != .default && block.type != .callout ? 6 : 2)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(block.type == .callout ? Color.clear : BlockEditorTheme.blockBackground(for: block.colorTone, scheme: colorScheme)))
            }
            .overlay(alignment: .topLeading) { if !callbacks.isReadOnly && isInsideColumn { leftGutterHandles.offset(x: -42, y: topHandleOffset) } }
            .contentShape(Rectangle()).onHover { isHovered = $0 }

            if activeSlashAnchorId == block.id {
                callbacks.slashMenuBuilder(block.id)
                    .padding(.leading, isInsideColumn ? 4 : 46)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
            }
        }
        .zIndex(activeSlashAnchorId == block.id ? 100 : 0)
        .onChange(of: focusedBlockId) { _, next in if next == block.id && !isTextFieldFocused { isTextFieldFocused = true } }
        .onChange(of: isTextFieldFocused) { _, focused in if focused && focusedBlockId != block.id { focusedBlockId = block.id } }
    }

    private func addressableBlock<Content: View>(_ id: UUID, @ViewBuilder content: () -> Content) -> some View {
        content().background {
            if callbacks.highlightedBlockId == id { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(callbacks.accentColor.opacity(0.18)) }
        }.id(id)
    }

    private var topHandleOffset: CGFloat {
        switch block.type {
        case .heading1: return round(12 * zoomScale)
        case .heading2: return round(8 * zoomScale)
        case .heading3: return round(5 * zoomScale)
        case .callout, .codeBlock: return round(10 * zoomScale)
        default: return round(2 * zoomScale)
        }
    }

    private var notionVerticalGripIcon: some View {
        VStack(spacing: 2.2) { ForEach(0..<3, id: \.self) { _ in HStack(spacing: 2.2) { Circle().frame(width: 2.4, height: 2.4); Circle().frame(width: 2.4, height: 2.4) } } }
    }

    private var leftGutterHandles: some View {
        let visible = isHovered || activeSlashAnchorId == block.id
        let handleInk = BlockEditorTheme.notionInk(colorScheme).opacity(isHovered ? 0.55 : 0.36)
        return HStack(spacing: 2) {
            Button {
                let inserted = PageBlock.paragraph(""); callbacks.onInsertAfter(block.id, inserted)
                callbacks.onRequestFocus(inserted.id)
                withAnimation(AexusMotion.snappySpring) { callbacks.onOpenSlashMenu(inserted.id, "") }
            } label: {
                Image(systemName: "plus").font(.system(size: 11.5, weight: .medium)).foregroundStyle(handleInk)
                    .frame(width: 20, height: 22).contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 4, showHoverBackground: true))
            .aexusPointingHand().help(L10n.t("在下方添加块（输入 / 唤起命令）", "Add block below (type / for commands)"))

            Menu { blockActionMenuItems() } label: {
                notionVerticalGripIcon.foregroundStyle(handleInk).frame(width: 20, height: 22)
                    .background(BlockEditorTheme.hoverFill(colorScheme).opacity(isHovered ? 1 : 0), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20, height: 22).aexusPointingHand()
            .help(L10n.t("拖拽排序 · 点击转换块类型、分栏或配色", "Drag to reorder · Click to turn into, split columns, or style"))
        }
        .opacity(visible ? 1.0 : 0.001).allowsHitTesting(visible).animation(AexusMotion.microHover, value: visible)
    }

    @ViewBuilder
    private func blockActionMenuItems() -> some View {
        Menu(L10n.t("转换为", "Turn into")) {
            ForEach([PageBlockType.paragraph, .heading1, .heading2, .heading3, .todo, .bulletList, .numberedList, .toggle, .callout, .quote, .codeBlock, .equation]) { t in
                Button { callbacks.onMutateBlock(block.id) { $0.type = t; if t == .callout && $0.colorTone == .default { $0.colorTone = .blue } } } label: {
                    Label(t.localizedDisplayName, systemImage: t.systemImage)
                }
            }
        }
        if !isInsideColumn {
            Menu(L10n.t("多栏布局", "Columns")) {
                Button { callbacks.onTurnIntoColumns(block.id, 2) } label: { Label(L10n.t("转为两栏", "Turn into 2 Columns"), systemImage: "rectangle.split.2x1") }
                Button { callbacks.onTurnIntoColumns(block.id, 3) } label: { Label(L10n.t("转为三栏", "Turn into 3 Columns"), systemImage: "rectangle.split.3x1") }
                if block.type == .columnList { Divider(); Button { callbacks.onUnwrapColumns(block.id) } label: { Label(L10n.t("合并为单栏", "Merge to Single Column"), systemImage: "rectangle.portrait") } }
            }
        }
        Menu(L10n.t("颜色与高亮", "Color & Highlight")) {
            Section(L10n.t("背景高亮", "Background")) {
                ForEach(BlockColorTone.allCases) { tone in
                    Button { callbacks.onMutateBlock(block.id) { $0.colorTone = tone } } label: {
                        HStack { Text(L10n.t("\(tone.localizedDisplayName)背景", "\(tone.localizedDisplayName) Background")); if block.colorTone == tone { Image(systemName: "checkmark") } }
                    }
                }
            }
            Section(L10n.t("文字颜色", "Text Color")) {
                ForEach(BlockColorTone.allCases) { tone in
                    Button { callbacks.onMutateBlock(block.id) { $0.textColorTone = tone } } label: {
                        HStack { Text(L10n.t("\(tone.localizedDisplayName)文字", "\(tone.localizedDisplayName) Text")); if block.textColorTone == tone { Image(systemName: "checkmark") } }
                    }
                }
            }
        }
        Divider()
        Button { callbacks.onMoveBlockDirection(block.id, .up) } label: { Label(L10n.t("上移", "Move Up"), systemImage: "arrow.up") }
        Button { callbacks.onMoveBlockDirection(block.id, .down) } label: { Label(L10n.t("下移", "Move Down"), systemImage: "arrow.down") }
        if block.indentLevel < 4 { Button { callbacks.onMutateBlock(block.id) { $0.indentLevel = min(4, $0.indentLevel + 1) } } label: { Label(L10n.t("增加缩进", "Indent"), systemImage: "increase.indent") } }
        if block.indentLevel > 0 { Button { callbacks.onMutateBlock(block.id) { $0.indentLevel = max(0, $0.indentLevel - 1) } } label: { Label(L10n.t("减少缩进", "Outdent"), systemImage: "decrease.indent") } }
        Button { callbacks.onDuplicateBlock(block.id) } label: { Label(L10n.t("创建副本", "Duplicate"), systemImage: "plus.square.on.square") }
        if block.type != .syncedBlock { Button { callbacks.onConvertToSyncedBlock(block.id) } label: { Label(L10n.t("转为同步块", "Turn into Synced Block"), systemImage: "arrow.triangle.2.circlepath") } }
        else { Button { callbacks.onUnlinkSyncedBlock(block.id) } label: { Label(L10n.t("取消同步", "Unsync"), systemImage: "link.badge.plus") } }
        Button {
            #if canImport(AppKit)
            let link = "aexus://workspace/\(callbacks.pageId.uuidString)?block=\(block.id.uuidString)"
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string)
            #endif
        } label: { Label(L10n.t("复制块链接", "Copy Link to Block"), systemImage: "link") }
        Divider()
        Button(role: .destructive) { callbacks.onDeleteBlock(block.id) } label: { Label(L10n.t("删除块", "Delete Block"), systemImage: "trash") }
    }

    @ViewBuilder
    private var blockBodyContent: some View {
        switch block.type {
        case .paragraph:
            editableTextRow(placeholder: isTextFieldFocused ? L10n.t("输入内容，或键入 '/' 唤起命令", "Type something, or '/' for commands") : "",
                            font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign))
        case .heading1:
            editableTextRow(placeholder: L10n.t("一级标题", "Heading 1"), font: .system(size: baseBodySize + 14 * zoomScale, weight: .bold, design: callbacks.fontDesign)).padding(.top, 14).padding(.bottom, 2)
        case .heading2:
            editableTextRow(placeholder: L10n.t("二级标题", "Heading 2"), font: .system(size: baseBodySize + 8 * zoomScale, weight: .semibold, design: callbacks.fontDesign)).padding(.top, 10).padding(.bottom, 1)
        case .heading3:
            editableTextRow(placeholder: L10n.t("三级标题", "Heading 3"), font: .system(size: baseBodySize + 4 * zoomScale, weight: .semibold, design: callbacks.fontDesign)).padding(.top, 6)
        case .todo: todoBlockView
        case .bulletList:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").font(.system(size: baseBodySize + 2, weight: .bold)).foregroundStyle(.secondary)
                editableTextRow(placeholder: L10n.t("列表项", "List item"), font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign))
            }
        case .numberedList:
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(numberedIndex).").font(.system(size: baseBodySize - 0.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .trailing)
                editableTextRow(placeholder: L10n.t("列表项", "List item"), font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign))
            }
        case .toggle: toggleBlockView
        case .callout: calloutBlockView
        case .quote:
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(Color.primary.opacity(0.82)).frame(width: 3)
                editableTextRow(placeholder: L10n.t("引用内容…", "Empty quote…"), font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign)).padding(.vertical, 2)
            }.padding(.vertical, 3)
        case .codeBlock: codeBlockView
        case .equation: equationBlockView
        case .divider: VStack { Rectangle().fill(BlockEditorTheme.subtleBorder(colorScheme)).frame(height: 1) }.padding(.vertical, 10)
        case .columnList: MultiColumnBlockView(block: block, callbacks: callbacks, focusedBlockId: $focusedBlockId, activeSlashAnchorId: activeSlashAnchorId)
        case .subpageLink: subpageLinkBlockView
        case .syncedBlock: syncedBlockView
        case .inlineDatabase: inlineDatabaseBlockView
        case .mindMapEmbed: mindMapEmbedView
        case .tableOfContents: tableOfContentsBlockView
        case .bookmark: bookmarkBlockView
        case .simpleTable: simpleTableBlockView
        }
    }

    private var simpleTableBlockView: some View {
        let rows = block.tableRows, hasHeader = block.tableHasHeaderRow, colCount = max(1, rows.first?.count ?? 3)
        return VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { cIdx in
                            let cellBinding = Binding<String>(get: { cIdx < row.count ? row[cIdx] : "" }, set: { next in
                                callbacks.onMutateBlock(block.id) { b in
                                    var updated = b.tableRows; guard rIdx < updated.count else { return }
                                    while updated[rIdx].count <= cIdx { updated[rIdx].append("") }
                                    updated[rIdx][cIdx] = next; b.tableRows = updated
                                }
                            })
                            TextField((rIdx == 0 && hasHeader) ? L10n.t("表头", "Header") : "", text: cellBinding, axis: .vertical)
                                .textFieldStyle(.plain)
                                .font(.system(size: max(12.5, baseBodySize - 1.5), weight: (rIdx == 0 && hasHeader) ? .semibold : .regular, design: callbacks.fontDesign))
                                .foregroundStyle(BlockEditorTheme.notionInk(colorScheme)).disabled(callbacks.isReadOnly)
                                .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                                .background((rIdx == 0 && hasHeader) ? BlockEditorTheme.hoverFill(colorScheme) : Color.clear)
                                .overlay(alignment: .trailing) { if cIdx < colCount - 1 { Rectangle().fill(BlockEditorTheme.subtleBorder(colorScheme)).frame(width: 0.75) } }
                        }
                    }
                    .overlay(alignment: .bottom) { if rIdx < rows.count - 1 { Rectangle().fill(BlockEditorTheme.subtleBorder(colorScheme)).frame(height: 0.75) } }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.85))
            if !callbacks.isReadOnly && isHovered {
                HStack(spacing: 8) {
                    Button { callbacks.onMutateBlock(block.id) { $0.tableRows.append(Array(repeating: "", count: colCount)) } } label: {
                        Label(L10n.t("添加行", "Add Row"), systemImage: "plus").font(.system(size: 11, weight: .medium))
                    }.buttonStyle(.plain).foregroundStyle(.secondary).aexusPointingHand()
                    Button {
                        callbacks.onMutateBlock(block.id) { b in
                            var updated = b.tableRows
                            for i in updated.indices { updated[i].append(i == 0 && b.tableHasHeaderRow ? L10n.t("列 \(colCount + 1)", "Col \(colCount + 1)") : "") }
                            b.tableRows = updated
                        }
                    } label: { Label(L10n.t("添加列", "Add Column"), systemImage: "plus").font(.system(size: 11, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).aexusPointingHand()
                    Button { callbacks.onMutateBlock(block.id) { $0.tableHasHeaderRow.toggle() } } label: {
                        Label(hasHeader ? L10n.t("表头已开启", "Header On") : L10n.t("无表头", "No Header"), systemImage: "rectangle.topthird.inset.filled").font(.system(size: 11, weight: .medium))
                    }.buttonStyle(.plain).foregroundStyle(hasHeader ? callbacks.accentColor : .secondary).aexusPointingHand()
                    if rows.count > 1 {
                        Button { callbacks.onMutateBlock(block.id) { if $0.tableRows.count > 1 { $0.tableRows.removeLast() } } } label: {
                            Text(L10n.t("删末行", "Del Row")).font(.system(size: 11)).foregroundStyle(.secondary)
                        }.buttonStyle(.plain).aexusPointingHand()
                    }
                }.padding(.horizontal, 4).transition(.opacity)
            }
        }.padding(.vertical, 4)
    }

    private func editableTextRow(placeholder: String, font: Font, isStrikethrough: Bool = false) -> some View {
        let resolvedSize: CGFloat = {
            switch block.type {
            case .heading1: return round(30 * zoomScale)
            case .heading2: return round(22 * zoomScale)
            case .heading3: return round(17.5 * zoomScale)
            case .callout: return max(12, baseBodySize - 0.5)
            default: return baseBodySize
            }
        }()
        let resolvedWeight: NSFont.Weight = {
            switch block.type {
            case .heading1, .heading2: return .bold
            case .heading3: return .semibold
            default: return .regular
            }
        }()
        let defaultNSColor: NSColor = isStrikethrough ? .secondaryLabelColor
            : (block.textColorTone == .default ? .labelColor : AexusInlineColorStripMenuView.nsColor(fromHex: block.textColorTone.swatchHex))
        return BlockRichTextView(
            blockId: block.id, text: block.text, richRuns: block.richRuns, placeholder: placeholder,
            fontSize: resolvedSize, fontWeight: resolvedWeight, fontDesign: callbacks.fontDesign,
            defaultTextColor: defaultNSColor, isStrikethrough: isStrikethrough, isReadOnly: callbacks.isReadOnly,
            shouldFocus: focusedBlockId == block.id,
            onCommitRuns: { handleRichTextMutation(plainText: $0, runs: $1) },
            onReturn: { handleReturnKey() },
            onBackspaceWhenEmpty: {
                if block.type != .paragraph { callbacks.onMutateBlock(block.id) { $0.type = .paragraph } } else { callbacks.onDeleteBlock(block.id) }
            },
            onIndentDelta: { delta in callbacks.onMutateBlock(block.id) { $0.indentLevel = max(0, min(6, $0.indentLevel + delta)) } },
            onFocusChanged: { focused in
                if focused {
                    if focusedBlockId != block.id { focusedBlockId = block.id }
                } else if focusedBlockId == block.id {
                    focusedBlockId = nil
                }
            }
        )
    }

    private func handleRichTextMutation(plainText: String, runs: [TextRun]) {
        if block.type == .paragraph, let matched = BlockTreeEngine.detectMarkdownPrefix(in: plainText) {
            let inferredLang: String? = (matched.newType == .codeBlock && plainText.hasPrefix("```"))
                ? { let raw = String(plainText.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines); return raw.isEmpty ? nil : BlockCodeLanguage.normalize(raw) }() : nil
            callbacks.onMutateBlock(block.id) { target in
                target.type = matched.newType; target.isChecked = matched.isChecked; target.text = matched.remainingText
                target.richRuns = matched.remainingText.isEmpty ? [] : [TextRun(text: matched.remainingText)]
                if let inferredLang { target.codeLanguage = inferredLang }
            }
            callbacks.onCloseSlashMenu()
            if matched.newType == .divider { let next = PageBlock.paragraph(""); callbacks.onInsertAfter(block.id, next); callbacks.onRequestFocus(next.id) }
            return
        }
        if let slashRange = extractSlashQuery(from: plainText) {
            callbacks.onMutateBlock(block.id) { $0.text = plainText; $0.richRuns = runs }
            callbacks.onOpenSlashMenu(block.id, slashRange); return
        } else if activeSlashAnchorId == block.id { callbacks.onCloseSlashMenu() }
        callbacks.onMutateBlock(block.id) { $0.text = plainText; $0.richRuns = runs }
    }

    private func extractSlashQuery(from text: String) -> String? {
        guard block.type != .codeBlock && block.type != .equation, text.hasPrefix("/") else { return nil }
        let afterSlash = String(text.dropFirst())
        return (!afterSlash.contains(" ") && !afterSlash.contains("\n") && afterSlash.count <= 24) ? afterSlash : nil
    }

    private func handleReturnKey(currentTextOverride: String? = nil) {
        guard activeSlashAnchorId != block.id else { return }
        if block.type.isListBlock && (currentTextOverride ?? block.text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            callbacks.onMutateBlock(block.id) { $0.type = .paragraph }; return
        }
        let nextBlock = PageBlock(type: block.type.isListBlock ? block.type : .paragraph, indentLevel: block.indentLevel)
        callbacks.onInsertAfter(block.id, nextBlock); callbacks.onRequestFocus(nextBlock.id)
    }

    private var todoBlockView: some View {
        let boxSize = round(16 * zoomScale)
        return HStack(alignment: .top, spacing: 9) {
            Button {
                guard !callbacks.isReadOnly else { return }
                withAnimation(WorkspaceDesignTokens.checkboxSpring) { callbacks.onMutateBlock(block.id) { $0.isChecked.toggle() } }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(block.isChecked ? BlockEditorTheme.notionBlue : Color.clear).frame(width: boxSize, height: boxSize)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(block.isChecked ? BlockEditorTheme.notionBlue : BlockEditorTheme.notionInk(colorScheme).opacity(0.65), lineWidth: 1.4))
                    if block.isChecked { Image(systemName: "checkmark").font(.system(size: round(10 * zoomScale), weight: .bold)).foregroundStyle(.white) }
                }.padding(.top, round(3 * zoomScale))
            }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.92, cornerRadius: 3)).aexusPointingHand()
            editableTextRow(placeholder: L10n.t("待办事项", "To-do"), font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign), isStrikethrough: block.isChecked)
        }
    }

    private var toggleBlockView: some View {
        let isTemporarilyExpanded = callbacks.temporarilyExpandedToggleIds.contains(block.id), isExpanded = block.isExpanded || isTemporarilyExpanded
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Button {
                    withAnimation(AexusMotion.snappySpring) {
                        if isTemporarilyExpanded { callbacks.onCloseTemporaryToggle(block.id) } else { callbacks.onMutateBlock(block.id) { $0.isExpanded.toggle() } }
                    }
                } label: {
                    Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8.5 * zoomScale, weight: .bold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 20, height: round(22 * zoomScale))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 5, showHoverBackground: true)).aexusPointingHand()
                editableTextRow(placeholder: L10n.t("折叠标题", "Toggle"), font: .system(size: baseBodySize, weight: .medium, design: callbacks.fontDesign))
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(block.children.enumerated()), id: \.element.id) { idx, child in
                        BlockItemRowView(block: child, numberedIndex: idx + 1, isInsideColumn: isInsideColumn, callbacks: callbacks, focusedBlockId: $focusedBlockId, activeSlashAnchorId: activeSlashAnchorId)
                    }
                    if !callbacks.isReadOnly {
                        Button {
                            let child = PageBlock.paragraph(""); callbacks.onInsertInsideToggle(block.id, child); callbacks.onRequestFocus(child.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                                Text(block.children.isEmpty ? L10n.t("空白折叠块 · 点击在内部添加内容", "Empty toggle · Click to add content inside") : L10n.t("在折叠块内添加", "Add inside toggle")).font(.system(size: 11.5))
                            }.foregroundStyle(.tertiary).padding(.vertical, 2)
                        }.buttonStyle(.plain).aexusPointingHand()
                    }
                }.padding(.leading, 22)
            }
        }
    }

    private var calloutBlockView: some View {
        let activeTone = block.colorTone == .default ? BlockColorTone.blue : block.colorTone
        let toneOptions: [BlockColorTone] = [.blue, .green, .yellow, .orange, .purple, .red, .gray]
        return HStack(alignment: .top, spacing: 10) {
            Button { if !callbacks.isReadOnly { isCalloutIconPickerOpen.toggle() } } label: {
                BlockPageIconBadge(icon: block.calloutIcon, size: 18, accentColor: Color(wsHex: activeTone.swatchHex))
                    .frame(width: 26, height: 26).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isCalloutIconPickerOpen, arrowEdge: .bottom) {
                BlockPageIconPickerPopover(currentIcon: block.calloutIcon, accentColor: Color(wsHex: activeTone.swatchHex)) { nextIcon in
                    callbacks.onMutateBlock(block.id) { $0.calloutIcon = nextIcon }; isCalloutIconPickerOpen = false
                }
            }
            editableTextRow(placeholder: L10n.t("输入提示内容…", "Type callout text…"), font: .system(size: baseBodySize - 0.5, weight: .regular, design: callbacks.fontDesign)).padding(.top, 3)
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BlockEditorTheme.blockBackground(for: activeTone, scheme: colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(wsHex: activeTone.swatchHex).opacity(0.20), lineWidth: 0.75))
        .overlay(alignment: .topTrailing) {
            if isHovered && !callbacks.isReadOnly {
                HStack(spacing: 4) {
                    ForEach(toneOptions) { tone in
                        Button { callbacks.onMutateBlock(block.id) { $0.colorTone = tone } } label: {
                            Circle().fill(Color(wsHex: tone.swatchHex)).frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.primary.opacity(activeTone == tone ? 0.65 : 0), lineWidth: 1.2))
                        }.buttonStyle(.plain).aexusPointingHand().help(tone.localizedDisplayName)
                    }
                }
                .padding(.horizontal, 7).padding(.vertical, 4).background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.6))
                .padding(.top, 6).padding(.trailing, 8).transition(.opacity)
            }
        }.padding(.vertical, 2)
    }

    private var codeBlockView: some View {
        let lineCount = max(1, block.text.split(separator: "\n", omittingEmptySubsequences: false).count)
        let codeField = TextField(L10n.t("// 输入代码…", "// Type code…"), text: Binding(get: { block.text }, set: { n in callbacks.onMutateBlock(block.id) { $0.text = n } }), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 13 * zoomScale, weight: .regular, design: .monospaced))
            .focused($isTextFieldFocused).disabled(callbacks.isReadOnly)
            .padding(.leading, block.showLineNumbers ? 0 : 12).padding(.trailing, 12).padding(.vertical, 10)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(BlockCodeLanguage.allCases) { lang in
                        Button { callbacks.onMutateBlock(block.id) { $0.codeLanguage = lang.rawValue } } label: {
                            HStack { Text(lang.localizedDisplayName); if block.codeLanguage == lang.rawValue { Image(systemName: "checkmark") } }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 10.5, weight: .semibold))
                        Text(BlockCodeLanguage(rawValue: block.codeLanguage)?.localizedDisplayName ?? block.codeLanguage.capitalized).font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }.foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 3.5)
                        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                Spacer()
                Button { callbacks.onMutateBlock(block.id) { $0.showLineNumbers.toggle() } } label: {
                    Text("#").font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(block.showLineNumbers ? callbacks.accentColor : .secondary).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(block.showLineNumbers ? callbacks.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }.buttonStyle(.plain).aexusPointingHand().help(L10n.t("显示/隐藏行号", "Show/Hide Line Numbers"))
                Button { callbacks.onMutateBlock(block.id) { $0.wrapCode.toggle() } } label: {
                    Image(systemName: "arrow.turn.down.left").font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(block.wrapCode ? callbacks.accentColor : .secondary).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(block.wrapCode ? callbacks.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }.buttonStyle(.plain).aexusPointingHand().help(L10n.t("切换自动换行", "Toggle Line Wrap"))
                Button {
                    #if canImport(AppKit)
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(block.text, forType: .string)
                    #endif
                    withAnimation(.easeOut(duration: 0.15)) { isCopiedCodeFeedback = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { isCopiedCodeFeedback = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopiedCodeFeedback ? "checkmark" : "doc.on.doc").font(.system(size: 10.5, weight: .semibold))
                        Text(isCopiedCodeFeedback ? L10n.t("已复制", "Copied") : L10n.t("复制", "Copy")).font(.system(size: 11, weight: .medium))
                    }.foregroundStyle(isCopiedCodeFeedback ? Color(wsHex: "#34C759") : .secondary).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }.buttonStyle(.plain).aexusPointingHand()
            }.padding(.horizontal, 10).padding(.vertical, 6)
            Rectangle().fill(BlockEditorTheme.subtleBorder(colorScheme)).frame(height: 0.5)
            HStack(alignment: .top, spacing: 10) {
                if block.showLineNumbers {
                    VStack(alignment: .trailing, spacing: 2.5) {
                        ForEach(1...lineCount, id: \.self) { Text("\($0)").font(.system(size: 12.5 * zoomScale, weight: .regular, design: .monospaced)).foregroundStyle(.tertiary) }
                    }.padding(.leading, 10).padding(.vertical, 10)
                }
                if block.wrapCode { codeField } else { ScrollView(.horizontal, showsIndicators: true) { codeField.fixedSize(horizontal: true, vertical: false) } }
            }
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(BlockEditorTheme.codeSurface(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75))
        .padding(.vertical, 3)
    }

    private var equationBlockView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    Label(L10n.t("数学公式", "Math Equation"), systemImage: "function").fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "function").accessibilityLabel(L10n.t("数学公式", "Math Equation")).help(L10n.t("数学公式", "Math Equation"))
                }.font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !callbacks.isReadOnly {
                    Button(isEditingEquationSource || block.text.isEmpty ? L10n.t("完成", "Done") : L10n.t("编辑 LaTeX", "Edit LaTeX")) { isEditingEquationSource.toggle() }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(callbacks.accentColor).fixedSize(horizontal: true, vertical: false)
                }
            }
            Text(block.text.isEmpty ? "E = mc^2" : prettifyMathPreview(block.text))
                .font(.system(size: 18, weight: .regular, design: .serif)).italic()
                .foregroundStyle(block.text.isEmpty ? .secondary : .primary).frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 8)
            if isEditingEquationSource || block.text.isEmpty {
                TextField(L10n.t("输入 LaTeX 公式，例如 \\sum_{i=1}^n x_i = \\mu", "LaTeX expression, e.g. \\sum_{i=1}^n x_i = \\mu"),
                          text: Binding(get: { block.text }, set: { n in callbacks.onMutateBlock(block.id) { $0.text = n } }))
                    .textFieldStyle(.roundedBorder).font(.system(size: 12.5, design: .monospaced)).focused($isTextFieldFocused)
            }
        }
        .padding(12).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)).padding(.vertical, 3)
    }

    private static let mathPreviewReplacements: [(String, String)] = [
        ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"), ("\\lambda", "λ"), ("\\mu", "μ"),
        ("\\sigma", "σ"), ("\\pi", "π"), ("\\sum", "∑"), ("\\int", "∫"), ("\\infty", "∞"), ("\\leq", "≤"),
        ("\\geq", "≥"), ("\\neq", "≠"), ("\\approx", "≈"), ("\\rightarrow", "→"), ("\\times", "×")
    ]
    private func prettifyMathPreview(_ raw: String) -> String { Self.mathPreviewReplacements.reduce(raw) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }

    private var subpageLinkBlockView: some View {
        let resolved = block.targetPageId.flatMap { tid in callbacks.availablePages.first { $0.id == tid && !$0.isDeleted } }
        let displayTitle = resolved?.localizedDisplayTitle ?? (block.text.isEmpty ? L10n.t("无标题子页面", "Untitled Subpage") : block.text)
        return Button {
            if let targetId = block.targetPageId { callbacks.onOpenSubpage?(targetId) }
            else if let created = callbacks.onCreateSubpage?(callbacks.pageId) {
                callbacks.onMutateBlock(block.id) { $0.targetPageId = created.id; $0.text = created.localizedDisplayTitle }; callbacks.onOpenSubpage?(created.id)
            }
        } label: {
            HStack(spacing: 9) {
                BlockPageIconBadge(icon: resolved?.icon ?? "doc.text", size: 16, accentColor: callbacks.accentColor)
                    .frame(width: 24, height: 24).background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(displayTitle).font(.system(size: baseBodySize - 0.5, weight: .semibold)).foregroundStyle(.primary).underline(isHovered, color: .secondary)
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7.5)
            .background(RoundedRectangle(cornerRadius: 8.5, style: .continuous).fill(isHovered ? BlockEditorTheme.hoverFill(colorScheme) : BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).stroke(isHovered ? callbacks.accentColor.opacity(0.40) : BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.85))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: 8.5)).aexusPointingHand().padding(.vertical, 2)
    }

    private var syncedBlockView: some View {
        let ringColor = BlockEditorTheme.syncedRingColor(colorScheme), refs = cachedSyncedRefs
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .bold)).foregroundStyle(ringColor)
                Text(L10n.t("同步块", "Synced Block")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ringColor)
                if !refs.isEmpty { Text(L10n.t("· \(refs.count) 个页面", "· \(refs.count) \(refs.count == 1 ? "page" : "pages")")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
                Spacer()
                if let srcId = block.syncedSourceId, !callbacks.availablePages.isEmpty {
                    Menu {
                        Section(L10n.t("同步镜像到页面", "Sync Mirror to Page")) {
                            ForEach(callbacks.availablePages.filter { $0.id != callbacks.pageId && !$0.isDeleted }) { targetPage in
                                Button(targetPage.localizedDisplayTitle) { callbacks.onLinkSyncedToPage(srcId, targetPage.id) }
                            }
                        }
                        if !refs.isEmpty {
                            Section(L10n.t("同步位置", "Synced Locations")) {
                                ForEach(refs) { ref in Button(ref.pageTitle.isEmpty ? L10n.t("无标题页面", "Untitled") : ref.pageTitle) { callbacks.onOpenSubpage?(ref.pageId) } }
                            }
                        }
                        Divider()
                        Button { callbacks.onUnlinkSyncedBlock(block.id) } label: { Label(L10n.t("取消此处同步", "Unsync Here"), systemImage: "link.badge.plus") }
                    } label: {
                        HStack(spacing: 3) { Text(L10n.t("同步选项", "Sync Options")).font(.system(size: 11, weight: .medium)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                            .foregroundStyle(.secondary).padding(.horizontal, 7).padding(.vertical, 3).background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5))
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).aexusPointingHand()
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(block.children.enumerated()), id: \.element.id) { idx, child in
                    addressableBlock(child.id) {
                        TextField(L10n.t("同步段落…", "Synced paragraph…"), text: Binding(get: { child.text }, set: { updatedText in
                            var updatedChildren = block.children; guard idx < updatedChildren.count else { return }
                            updatedChildren[idx].text = updatedText; callbacks.onMutateBlock(block.id) { $0.children = updatedChildren }
                            if let srcId = block.syncedSourceId { callbacks.onPropagateSyncedBlocks(srcId, updatedChildren) }
                        }), axis: .vertical).textFieldStyle(.plain).font(.system(size: baseBodySize, design: callbacks.fontDesign))
                    }
                }
                if !callbacks.isReadOnly {
                    Button {
                        var nextKids = block.children; nextKids.append(.paragraph(""))
                        callbacks.onMutateBlock(block.id) { $0.children = nextKids }
                        if let srcId = block.syncedSourceId { callbacks.onPropagateSyncedBlocks(srcId, nextKids) }
                    } label: { Label(L10n.t("添加同步行", "Add Synced Line"), systemImage: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).aexusPointingHand().padding(.top, 2)
                }
            }
        }
        .padding(11).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ringColor.opacity(colorScheme == .dark ? 0.06 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(ringColor.opacity(isHovered ? 0.72 : 0.42), lineWidth: 1.1)).padding(.vertical, 3)
        .task(id: block.syncedSourceId) {
            guard let srcId = block.syncedSourceId, let repo = callbacks.repository else { cachedSyncedRefs = []; return }
            cachedSyncedRefs = (try? repo.fetchSyncedBlockReferences(sourceId: srcId)) ?? []
        }
    }

    @ViewBuilder
    private var inlineDatabaseBlockView: some View {
        if let dbId = block.inlineDatabaseId, let customBuilder = callbacks.inlineDatabaseBuilder { customBuilder(dbId).padding(.vertical, 4) }
        else if let store = callbacks.workspaceStore, let dbId = block.inlineDatabaseId, store.databases.contains(where: { $0.id == dbId }) {
            InlineDatabaseEmbedView(store: store, databaseId: dbId, availableNotes: callbacks.availableNotes,
                                    accentColor: callbacks.accentColor, maxHeight: 440,
                                    maxAvailableWidth: nil,
                                    onOpenFullScreen: callbacks.onOpenDatabaseFullScreen,
                                    onDeleteBlock: callbacks.isReadOnly ? nil : { callbacks.onDeleteBlock(block.id) }).padding(.vertical, 4)
        } else { inlineDatabasePlaceholderChooser }
    }

    private var inlineDatabasePlaceholderChooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells").font(.system(size: 15, weight: .semibold)).foregroundStyle(callbacks.accentColor)
                Text(L10n.t("内嵌多视图数据库", "Inline Multi-View Database")).font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if let store = callbacks.workspaceStore {
                    Button {
                        if let created = store.createDatabase(title: block.text.isEmpty ? L10n.t("项目跟踪表", "Project Tracker") : block.text,
                                                              icon: "tablecells", colorHex: "#007AFF", defaultView: .table, parentPageId: callbacks.pageId) {
                            callbacks.onMutateBlock(block.id) { $0.inlineDatabaseId = created.id; $0.text = created.title }
                        }
                    } label: { Label(L10n.t("新建数据库", "Create New Database"), systemImage: "plus.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(callbacks.accentColor) }
                    .buttonStyle(.plain)
                }
                if !callbacks.isReadOnly {
                    Button { callbacks.onDeleteBlock(block.id) } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.94, cornerRadius: 6, showHoverBackground: true))
                    .aexusPointingHand()
                    .help(L10n.t("移除此数据库块", "Remove this database block"))
                }
            }
            if let store = callbacks.workspaceStore, !store.databases.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.databases) { db in
                            Button { callbacks.onMutateBlock(block.id) { $0.inlineDatabaseId = db.id; $0.text = db.title } } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: db.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(wsHex: db.colorHex))
                                    Text(db.title).font(.system(size: 12, weight: .medium))
                                }.padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(BlockEditorTheme.pageCanvas(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.7))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text(L10n.t("在此页面内直接关联或创建表格 / 看板 / 日历 / 画廊 / 时间线多视图数据库。", "Connect or create a structured Table / Kanban / Calendar / Gallery / Timeline database directly inside this page."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(14).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))).padding(.vertical, 4)
    }

    private var mindMapEmbedView: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(wsHex: "#AF52DE").opacity(0.15)).frame(width: 32, height: 32)
                Image(systemName: "arrow.triangle.branch").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color(wsHex: "#AF52DE"))
            }
            VStack(alignment: .leading, spacing: 2) {
                editableTextRow(placeholder: L10n.t("思维导图标题…", "Mind map title…"), font: .system(size: baseBodySize - 0.5, weight: .semibold))
                Text(block.metadata["summary"] ?? L10n.t("结构化思维导图引用", "Structured Mind Map Reference")).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if let mapId = block.embeddedEntityId, let onOpenMap = callbacks.onOpenMindMap {
                Button { onOpenMap(mapId) } label: {
                    Label(L10n.t("打开导图", "Open Map"), systemImage: "arrow.up.right").font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(wsHex: "#AF52DE")).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(wsHex: "#AF52DE").opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain)
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)).padding(.vertical, 2)
    }

    private var tableOfContentsBlockView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.indent").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Text(L10n.t("目录", "Table of Contents")).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            }
            if callbacks.allHeadings.isEmpty {
                Text(L10n.t("添加一级、二级或三级标题后将自动生成目录。", "Add H1, H2, or H3 headings to automatically generate a table of contents.")).font(.system(size: 12)).foregroundStyle(.tertiary).padding(.vertical, 2)
            } else {
                ForEach(callbacks.allHeadings) { h in
                    Button { callbacks.onScrollToHeading(h.id) } label: {
                        Text(h.title).font(.system(size: 12.5, weight: h.level == 1 ? .semibold : .regular)).foregroundStyle(.secondary)
                            .underline(color: .secondary.opacity(0.4)).padding(.leading, CGFloat(max(0, h.level - 1)) * 14).padding(.vertical, 1.5)
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.7)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.65)).padding(.vertical, 3)
    }

    private var bookmarkBlockView: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe").font(.system(size: 15, weight: .medium)).foregroundStyle(callbacks.accentColor)
                .frame(width: 30, height: 30).background(callbacks.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                editableTextRow(placeholder: L10n.t("书签标题", "Bookmark title"), font: .system(size: 13.5, weight: .semibold))
                TextField("https://example.com", text: Binding(get: { block.bookmarkURL ?? "" }, set: { n in callbacks.onMutateBlock(block.id) { $0.bookmarkURL = n } }))
                    .textFieldStyle(.plain).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            if let raw = block.bookmarkURL, let url = URL(string: raw.contains("://") ? raw : "https://\(raw)"), !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Link(destination: url) { Image(systemName: "arrow.up.right.square").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.secondary) }
            }
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(BlockEditorTheme.elevatedSurface(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)).padding(.vertical, 2)
    }
}
