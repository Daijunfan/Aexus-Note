import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Single Notion Block Renderer + Hover `+` & `⋮⋮` Action Handle Menu

internal struct BlockItemRowView: View {
    let block: PageBlock
    let numberedIndex: Int
    var isInsideColumn: Bool = false
    let callbacks: BlockTreeEditingCallbacks
    @Binding var focusedBlockId: UUID?
    let activeSlashAnchorId: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isTextFieldFocused: Bool
    @State private var isHovered: Bool = false
    @State private var isCalloutIconPickerOpen: Bool = false
    @State private var isCopiedCodeFeedback: Bool = false
    @State private var isEditingEquationSource: Bool = false

    private var baseBodySize: CGFloat {
        callbacks.isSmallText ? 14.0 : 15.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                if !callbacks.isReadOnly {
                    leftGutterHandles
                        .padding(.top, topHandleOffset)
                }

                blockBodyContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, CGFloat(block.indentLevel) * 20)
                    .padding(.horizontal, block.colorTone != .default && block.type != .callout ? 10 : 2)
                    .padding(.vertical, block.colorTone != .default && block.type != .callout ? 6 : 2)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(
                                block.type == .callout
                                    ? Color.clear
                                    : BlockEditorTheme.blockBackground(for: block.colorTone, scheme: colorScheme)
                            )
                    )
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }

            if activeSlashAnchorId == block.id {
                callbacks.slashMenuBuilder(block.id)
                    .padding(.leading, isInsideColumn ? 8 : 40)
                    .padding(.vertical, 3)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .topLeading)))
                    .zIndex(20)
            }
        }
        .onChange(of: focusedBlockId) { _, next in
            if next == block.id && !isTextFieldFocused {
                isTextFieldFocused = true
            }
        }
        .onChange(of: isTextFieldFocused) { _, focused in
            if focused && focusedBlockId != block.id {
                focusedBlockId = block.id
            }
        }
    }

    private var topHandleOffset: CGFloat {
        switch block.type {
        case .heading1: return 7
        case .heading2: return 5
        case .heading3: return 3
        case .callout, .codeBlock: return 8
        default: return 2
        }
    }

    // MARK: - Left Gutter Hover `+` & `⋮⋮` Handle Menu

    private var leftGutterHandles: some View {
        let visible = isHovered || isTextFieldFocused || activeSlashAnchorId == block.id

        return HStack(spacing: 1) {
            Button {
                let inserted = PageBlock.paragraph("")
                callbacks.onInsertAfter(block.id, inserted)
                callbacks.onOpenSlashMenu(inserted.id, "")
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 22)
                    .background(
                        BlockEditorTheme.hoverFill(colorScheme).opacity(isHovered ? 1 : 0),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .help("Click to add block below")

            Menu {
                blockActionMenuItems
            } label: {
                Image(systemName: "circle.grid.2x3.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 22)
                    .background(
                        BlockEditorTheme.hoverFill(colorScheme).opacity(isHovered ? 1 : 0),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 18, height: 22)
            .help("Block actions, Turn into, Columns & Color")
        }
        .opacity(visible ? 0.92 : 0.001)
        .animation(.easeOut(duration: 0.12), value: visible)
    }

    @ViewBuilder
    private var blockActionMenuItems: some View {
        Menu("Turn into") {
            ForEach([
                PageBlockType.paragraph,
                .heading1, .heading2, .heading3,
                .todo, .bulletList, .numberedList,
                .toggle, .callout, .quote, .codeBlock, .equation
            ]) { targetType in
                Button {
                    callbacks.onMutateBlock(block.id) { b in
                        b.type = targetType
                        if targetType == .callout && b.colorTone == .default {
                            b.colorTone = .blue
                        }
                    }
                } label: {
                    Label(targetType.displayName, systemImage: targetType.systemImage)
                }
            }
        }

        if !isInsideColumn {
            Menu("Columns Layout") {
                Button {
                    callbacks.onTurnIntoColumns(block.id, 2)
                } label: {
                    Label("Turn into 2 Columns", systemImage: "rectangle.split.2x1")
                }

                Button {
                    callbacks.onTurnIntoColumns(block.id, 3)
                } label: {
                    Label("Turn into 3 Columns", systemImage: "rectangle.split.3x1")
                }

                if block.type == .columnList {
                    Divider()
                    Button {
                        callbacks.onUnwrapColumns(block.id)
                    } label: {
                        Label("Unwrap Columns to Single Stack", systemImage: "rectangle.portrait")
                    }
                }
            }
        }

        Menu("Color & Highlight") {
            Section("Background Highlight") {
                ForEach(BlockColorTone.allCases) { tone in
                    Button {
                        callbacks.onMutateBlock(block.id) { $0.colorTone = tone }
                    } label: {
                        HStack {
                            Text("\(tone.displayName) Background")
                            if block.colorTone == tone {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Section("Text Ink") {
                ForEach(BlockColorTone.allCases) { tone in
                    Button {
                        callbacks.onMutateBlock(block.id) { $0.textColorTone = tone }
                    } label: {
                        HStack {
                            Text("\(tone.displayName) Text")
                            if block.textColorTone == tone {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        }

        Divider()

        Button {
            callbacks.onMoveBlockDirection(block.id, .up)
        } label: {
            Label("Move Up", systemImage: "arrow.up")
        }

        Button {
            callbacks.onMoveBlockDirection(block.id, .down)
        } label: {
            Label("Move Down", systemImage: "arrow.down")
        }

        if block.indentLevel < 4 {
            Button {
                callbacks.onMutateBlock(block.id) { $0.indentLevel = min(4, $0.indentLevel + 1) }
            } label: {
                Label("Indent Right", systemImage: "increase.indent")
            }
        }

        if block.indentLevel > 0 {
            Button {
                callbacks.onMutateBlock(block.id) { $0.indentLevel = max(0, $0.indentLevel - 1) }
            } label: {
                Label("Outdent Left", systemImage: "decrease.indent")
            }
        }

        Button {
            callbacks.onDuplicateBlock(block.id)
        } label: {
            Label("Duplicate Block", systemImage: "plus.square.on.square")
        }

        if block.type != .syncedBlock {
            Button {
                callbacks.onConvertToSyncedBlock(block.id)
            } label: {
                Label("Convert to Synced Block", systemImage: "arrow.triangle.2.circlepath")
            }
        } else {
            Button {
                callbacks.onUnlinkSyncedBlock(block.id)
            } label: {
                Label("Unlink Synced Block", systemImage: "link.badge.plus")
            }
        }

        Button {
            #if canImport(AppKit)
            let link = "aexus://workspace/\(callbacks.pageId.uuidString)?block=\(block.id.uuidString)"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            #endif
        } label: {
            Label("Copy Link to Block", systemImage: "link")
        }

        Divider()

        Button(role: .destructive) {
            callbacks.onDeleteBlock(block.id)
        } label: {
            Label("Delete Block", systemImage: "trash")
        }
    }

    // MARK: - Polymorphic Block Content Renderer

    @ViewBuilder
    private var blockBodyContent: some View {
        switch block.type {
        case .paragraph:
            editableTextRow(
                placeholder: isTextFieldFocused ? "Type '/' for commands, or write…" : "Write something…",
                font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign)
            )

        case .heading1:
            editableTextRow(
                placeholder: "Heading 1",
                font: .system(size: baseBodySize + 10, weight: .bold, design: callbacks.fontDesign)
            )
            .padding(.top, 8)
            .padding(.bottom, 2)

        case .heading2:
            editableTextRow(
                placeholder: "Heading 2",
                font: .system(size: baseBodySize + 5.5, weight: .bold, design: callbacks.fontDesign)
            )
            .padding(.top, 6)
            .padding(.bottom, 1)

        case .heading3:
            editableTextRow(
                placeholder: "Heading 3",
                font: .system(size: baseBodySize + 2.5, weight: .semibold, design: callbacks.fontDesign)
            )
            .padding(.top, 4)

        case .todo:
            todoBlockView

        case .bulletList:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.system(size: baseBodySize + 2, weight: .bold))
                    .foregroundStyle(.secondary)
                editableTextRow(
                    placeholder: "List item",
                    font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign)
                )
            }

        case .numberedList:
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(numberedIndex).")
                    .font(.system(size: baseBodySize - 0.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .trailing)
                editableTextRow(
                    placeholder: "List item",
                    font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign)
                )
            }

        case .toggle:
            toggleBlockView

        case .callout:
            calloutBlockView

        case .quote:
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(callbacks.accentColor.opacity(0.85))
                    .frame(width: 3)
                editableTextRow(
                    placeholder: "Empty quote",
                    font: .system(size: baseBodySize + 0.5, weight: .regular, design: .serif)
                )
                .padding(.vertical, 2)
            }
            .padding(.vertical, 3)

        case .codeBlock:
            codeBlockView

        case .equation:
            equationBlockView

        case .divider:
            VStack {
                Rectangle()
                    .fill(BlockEditorTheme.subtleBorder(colorScheme))
                    .frame(height: 1)
            }
            .padding(.vertical, 10)

        case .columnList:
            MultiColumnBlockView(
                block: block,
                callbacks: callbacks,
                focusedBlockId: $focusedBlockId,
                activeSlashAnchorId: activeSlashAnchorId
            )

        case .subpageLink:
            subpageLinkBlockView

        case .syncedBlock:
            syncedBlockView

        case .inlineDatabase:
            inlineDatabaseBlockView

        case .studyExcerptEmbed:
            studyExcerptEmbedView

        case .mindMapEmbed:
            mindMapEmbedView

        case .tableOfContents:
            tableOfContentsBlockView

        case .bookmark:
            bookmarkBlockView
        }
    }

    // MARK: - Shared Text Editing Primitive (Slash Trigger + Markdown Prefix Auto-Convert + Enter Next Block)

    private func editableTextRow(placeholder: String, font: Font, isStrikethrough: Bool = false) -> some View {
        let binding = Binding<String>(
            get: { block.text },
            set: { newValue in
                handleTextMutation(newValue)
            }
        )

        return TextField(placeholder, text: binding, axis: .vertical)
            .textFieldStyle(.plain)
            .font(font)
            .strikethrough(isStrikethrough, color: .secondary)
            .foregroundStyle(
                isStrikethrough
                    ? Color.secondary
                    : BlockEditorTheme.blockTextForeground(for: block.textColorTone, scheme: colorScheme)
            )
            .focused($isTextFieldFocused)
            .disabled(callbacks.isReadOnly)
            .onSubmit {
                handleReturnKey()
            }
    }

    private func handleTextMutation(_ newValue: String) {
        // 1. Detect Enter inside multi-line SwiftUI TextField for single-line semantic blocks
        if block.type != .codeBlock && block.type != .callout && block.type != .quote,
           newValue.hasSuffix("\n") && !block.text.hasSuffix("\n") {
            let trimmed = String(newValue.dropLast())
            callbacks.onMutateBlock(block.id) { $0.text = trimmed }
            handleReturnKey(currentTextOverride: trimmed)
            return
        }

        // 2. Auto-transform Notion Markdown prefixes ("# ", "## ", "### ", "[] ", "- ", "1. ", ">> ", "> ", "---", "```lang ")
        if block.type == .paragraph,
           let matched = BlockTreeEngine.detectMarkdownPrefix(in: newValue) {
            let inferredLang: String? = {
                guard matched.newType == .codeBlock, newValue.hasPrefix("```") else { return nil }
                let rawLang = String(newValue.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                return rawLang.isEmpty ? nil : BlockCodeLanguage.normalize(rawLang)
            }()
            callbacks.onMutateBlock(block.id) { target in
                target.type = matched.newType
                target.isChecked = matched.isChecked
                target.text = matched.remainingText
                if let inferredLang {
                    target.codeLanguage = inferredLang
                }
            }
            callbacks.onCloseSlashMenu()
            if matched.newType == .divider {
                let next = PageBlock.paragraph("")
                callbacks.onInsertAfter(block.id, next)
                callbacks.onRequestFocus(next.id)
            }
            return
        }

        // 3. Slash command menu trigger ("/" or "/query")
        if let slashRange = extractSlashQuery(from: newValue) {
            callbacks.onMutateBlock(block.id) { $0.text = newValue }
            callbacks.onOpenSlashMenu(block.id, slashRange)
            return
        } else if activeSlashAnchorId == block.id {
            callbacks.onCloseSlashMenu()
        }

        callbacks.onMutateBlock(block.id) { $0.text = newValue }
    }

    private func extractSlashQuery(from text: String) -> String? {
        guard block.type != .codeBlock && block.type != .equation else { return nil }
        if text.hasPrefix("/") {
            let afterSlash = String(text.dropFirst())
            if !afterSlash.contains(" ") && !afterSlash.contains("\n") && afterSlash.count <= 24 {
                return afterSlash
            }
        }
        return nil
    }

    private func handleReturnKey(currentTextOverride: String? = nil) {
        if activeSlashAnchorId == block.id {
            return
        }
        let currentText = currentTextOverride ?? block.text
        // Pressing Enter on an empty list item exits the list back to a normal paragraph (authentic Notion UX!)
        if block.type.isListBlock && currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            callbacks.onMutateBlock(block.id) { $0.type = .paragraph }
            return
        }
        let nextType: PageBlockType = block.type.isListBlock ? block.type : .paragraph
        let nextBlock = PageBlock(type: nextType, indentLevel: block.indentLevel)
        callbacks.onInsertAfter(block.id, nextBlock)
        callbacks.onRequestFocus(nextBlock.id)
    }

    // MARK: - Specialized Block Views

    private var todoBlockView: some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                guard !callbacks.isReadOnly else { return }
                withAnimation(WorkspaceDesignTokens.checkboxSpring) {
                    callbacks.onMutateBlock(block.id) { $0.isChecked.toggle() }
                }
            } label: {
                Image(systemName: block.isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(block.isChecked ? callbacks.accentColor : .secondary)
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)

            editableTextRow(
                placeholder: "To-do",
                font: .system(size: baseBodySize, weight: .regular, design: callbacks.fontDesign),
                isStrikethrough: block.isChecked
            )
        }
    }

    private var toggleBlockView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Button {
                    withAnimation(.snappy(duration: 0.20)) {
                        callbacks.onMutateBlock(block.id) { $0.isExpanded.toggle() }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(block.isExpanded ? 90 : 0))
                        .frame(width: 18, height: 22)
                }
                .buttonStyle(.plain)

                editableTextRow(
                    placeholder: "Toggle header",
                    font: .system(size: baseBodySize, weight: .medium, design: callbacks.fontDesign)
                )
            }

            if block.isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(block.children.enumerated()), id: \.element.id) { idx, child in
                        BlockItemRowView(
                            block: child,
                            numberedIndex: idx + 1,
                            isInsideColumn: isInsideColumn,
                            callbacks: callbacks,
                            focusedBlockId: $focusedBlockId,
                            activeSlashAnchorId: activeSlashAnchorId
                        )
                    }

                    if !callbacks.isReadOnly {
                        Button {
                            let child = PageBlock.paragraph("")
                            callbacks.onInsertInsideToggle(block.id, child)
                            callbacks.onRequestFocus(child.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(block.children.isEmpty ? "Empty toggle · Click to add inside" : "Add inside toggle")
                                    .font(.system(size: 11.5))
                            }
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 20)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(BlockEditorTheme.subtleBorder(colorScheme))
                        .frame(width: 1.5)
                        .padding(.leading, 8)
                        .padding(.vertical, 2)
                }
            }
        }
    }

    private var calloutBlockView: some View {
        let activeTone = block.colorTone == .default ? BlockColorTone.blue : block.colorTone
        let toneOptions: [BlockColorTone] = [.blue, .green, .yellow, .orange, .purple, .red, .gray]

        return HStack(alignment: .top, spacing: 10) {
            Button {
                guard !callbacks.isReadOnly else { return }
                isCalloutIconPickerOpen.toggle()
            } label: {
                BlockPageIconBadge(icon: block.calloutIcon, size: 18, accentColor: Color(wsHex: activeTone.swatchHex))
                    .frame(width: 26, height: 26)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isCalloutIconPickerOpen, arrowEdge: .bottom) {
                BlockPageIconPickerPopover(
                    currentIcon: block.calloutIcon,
                    accentColor: Color(wsHex: activeTone.swatchHex)
                ) { nextIcon in
                    callbacks.onMutateBlock(block.id) { $0.calloutIcon = nextIcon }
                    isCalloutIconPickerOpen = false
                }
            }

            editableTextRow(
                placeholder: "Write a callout note…",
                font: .system(size: baseBodySize - 0.5, weight: .regular, design: callbacks.fontDesign)
            )
            .padding(.top, 3)

            if isHovered && !callbacks.isReadOnly {
                HStack(spacing: 4) {
                    ForEach(toneOptions) { tone in
                        Button {
                            callbacks.onMutateBlock(block.id) { $0.colorTone = tone }
                        } label: {
                            Circle()
                                .fill(Color(wsHex: tone.swatchHex))
                                .frame(width: 10, height: 10)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(activeTone == tone ? 0.65 : 0), lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(tone.displayName)
                    }
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(BlockEditorTheme.blockBackground(for: activeTone, scheme: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color(wsHex: activeTone.swatchHex).opacity(0.24), lineWidth: 0.75)
        )
        .padding(.vertical, 2)
    }

    private var codeBlockView: some View {
        let codeLines = block.text.split(separator: "\n", omittingEmptySubsequences: false)
        let lineCount = max(1, codeLines.count)

        return VStack(alignment: .leading, spacing: 0) {
            // Top Code Header Bar (Language Picker + Line Numbers + Wrap + 1-Click Copy)
            HStack(spacing: 8) {
                Menu {
                    ForEach(BlockCodeLanguage.allCases) { lang in
                        Button {
                            callbacks.onMutateBlock(block.id) { $0.codeLanguage = lang.rawValue }
                        } label: {
                            HStack {
                                Text(lang.displayName)
                                if block.codeLanguage == lang.rawValue {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(BlockCodeLanguage(rawValue: block.codeLanguage)?.displayName ?? block.codeLanguage.capitalized)
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                Spacer()

                Button {
                    callbacks.onMutateBlock(block.id) { $0.showLineNumbers.toggle() }
                } label: {
                    Text("#")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(block.showLineNumbers ? callbacks.accentColor : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            block.showLineNumbers ? callbacks.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle line numbers")

                Button {
                    callbacks.onMutateBlock(block.id) { $0.wrapCode.toggle() }
                } label: {
                    Image(systemName: "arrow.turn.down.left")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(block.wrapCode ? callbacks.accentColor : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            block.wrapCode ? callbacks.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("Toggle soft wrap")

                Button {
                    #if canImport(AppKit)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(block.text, forType: .string)
                    #endif
                    withAnimation(.easeOut(duration: 0.15)) {
                        isCopiedCodeFeedback = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        isCopiedCodeFeedback = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopiedCodeFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(isCopiedCodeFeedback ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isCopiedCodeFeedback ? Color(wsHex: "#34C759") : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            Divider()

            HStack(alignment: .top, spacing: 10) {
                if block.showLineNumbers {
                    VStack(alignment: .trailing, spacing: 2.5) {
                        ForEach(1...lineCount, id: \.self) { num in
                            Text("\(num)")
                                .font(.system(size: 12.5, weight: .regular, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 10)
                }

                let codeBinding = Binding<String>(
                    get: { block.text },
                    set: { next in callbacks.onMutateBlock(block.id) { $0.text = next } }
                )
                TextField("// Write code…", text: codeBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .regular, design: .monospaced))
                    .focused($isTextFieldFocused)
                    .disabled(callbacks.isReadOnly)
                    .padding(.leading, block.showLineNumbers ? 0 : 12)
                    .padding(.trailing, 12)
                    .padding(.vertical, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(BlockEditorTheme.codeSurface(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
        .padding(.vertical, 3)
    }

    private var equationBlockView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Math Equation", systemImage: "function")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !callbacks.isReadOnly {
                    Button(isEditingEquationSource || block.text.isEmpty ? "Done" : "Edit LaTeX") {
                        isEditingEquationSource.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(callbacks.accentColor)
                }
            }

            Text(block.text.isEmpty ? "E = mc^2" : prettifyMathPreview(block.text))
                .font(.system(size: 18, weight: .regular, design: .serif))
                .italic()
                .foregroundStyle(block.text.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 8)

            if isEditingEquationSource || block.text.isEmpty {
                let eqBinding = Binding<String>(
                    get: { block.text },
                    set: { next in callbacks.onMutateBlock(block.id) { $0.text = next } }
                )
                TextField("LaTeX expression, e.g. \\sum_{i=1}^n x_i = \\mu", text: eqBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .focused($isTextFieldFocused)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
        .padding(.vertical, 3)
    }

    private func prettifyMathPreview(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\alpha", with: "α")
            .replacingOccurrences(of: "\\beta", with: "β")
            .replacingOccurrences(of: "\\gamma", with: "γ")
            .replacingOccurrences(of: "\\delta", with: "δ")
            .replacingOccurrences(of: "\\lambda", with: "λ")
            .replacingOccurrences(of: "\\mu", with: "μ")
            .replacingOccurrences(of: "\\sigma", with: "σ")
            .replacingOccurrences(of: "\\pi", with: "π")
            .replacingOccurrences(of: "\\sum", with: "∑")
            .replacingOccurrences(of: "\\int", with: "∫")
            .replacingOccurrences(of: "\\infty", with: "∞")
            .replacingOccurrences(of: "\\leq", with: "≤")
            .replacingOccurrences(of: "\\geq", with: "≥")
            .replacingOccurrences(of: "\\neq", with: "≠")
            .replacingOccurrences(of: "\\approx", with: "≈")
            .replacingOccurrences(of: "\\rightarrow", with: "→")
            .replacingOccurrences(of: "\\times", with: "×")
    }

    private var subpageLinkBlockView: some View {
        let resolvedTarget = block.targetPageId.flatMap { tid in
            callbacks.availablePages.first(where: { $0.id == tid && !$0.isDeleted })
        }
        let displayTitle = resolvedTarget?.displayTitle ?? (block.text.isEmpty ? "Untitled Sub-page" : block.text)
        let displayIcon = resolvedTarget?.icon ?? "doc.text"

        return Button {
            if let targetId = block.targetPageId {
                callbacks.onOpenSubpage?(targetId)
            } else if let created = callbacks.onCreateSubpage?(callbacks.pageId) {
                callbacks.onMutateBlock(block.id) {
                    $0.targetPageId = created.id
                    $0.text = created.displayTitle
                }
                callbacks.onOpenSubpage?(created.id)
            }
        } label: {
            HStack(spacing: 9) {
                BlockPageIconBadge(icon: displayIcon, size: 16, accentColor: callbacks.accentColor)
                    .frame(width: 24, height: 24)
                    .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Text(displayTitle)
                    .font(.system(size: baseBodySize - 0.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .underline(isHovered, color: .secondary)

                Spacer()

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? BlockEditorTheme.hoverFill(colorScheme) : BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    private var syncedBlockView: some View {
        let ringColor = BlockEditorTheme.syncedRingColor(colorScheme)
        let refs: [SyncedBlockReference] = {
            guard let srcId = block.syncedSourceId, let repo = callbacks.repository else { return [] }
            return (try? repo.fetchSyncedBlockReferences(sourceId: srcId)) ?? []
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ringColor)
                Text("Synced Block")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(ringColor)
                if !refs.isEmpty {
                    Text("· \(refs.count) \(refs.count == 1 ? "page" : "pages")")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let srcId = block.syncedSourceId, !callbacks.availablePages.isEmpty {
                    Menu {
                        Section("Sync Mirror To Page") {
                            ForEach(callbacks.availablePages.filter { $0.id != callbacks.pageId && !$0.isDeleted }) { targetPage in
                                Button {
                                    callbacks.onLinkSyncedToPage(srcId, targetPage.id)
                                } label: {
                                    Text(targetPage.displayTitle)
                                }
                            }
                        }
                        if !refs.isEmpty {
                            Section("Locations") {
                                ForEach(refs) { ref in
                                    Button {
                                        callbacks.onOpenSubpage?(ref.pageId)
                                    } label: {
                                        Text(ref.pageTitle)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            callbacks.onUnlinkSyncedBlock(block.id)
                        } label: {
                            Label("Unlink Here", systemImage: "link.badge.plus")
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("Sync Options")
                                .font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(block.children.enumerated()), id: \.element.id) { idx, child in
                    let syncedChildBinding = Binding<String>(
                        get: { child.text },
                        set: { updatedText in
                            var updatedChildren = block.children
                            if idx < updatedChildren.count {
                                updatedChildren[idx].text = updatedText
                                callbacks.onMutateBlock(block.id) { $0.children = updatedChildren }
                                if let srcId = block.syncedSourceId {
                                    callbacks.onPropagateSyncedBlocks(srcId, updatedChildren)
                                }
                            }
                        }
                    )
                    TextField("Synced paragraph…", text: syncedChildBinding, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: baseBodySize, design: callbacks.fontDesign))
                }

                if !callbacks.isReadOnly {
                    Button {
                        var nextKids = block.children
                        nextKids.append(.paragraph(""))
                        callbacks.onMutateBlock(block.id) { $0.children = nextKids }
                        if let srcId = block.syncedSourceId {
                            callbacks.onPropagateSyncedBlocks(srcId, nextKids)
                        }
                    } label: {
                        Label("Add synced line", systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ringColor.opacity(colorScheme == .dark ? 0.06 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(ringColor.opacity(isHovered ? 0.72 : 0.42), lineWidth: 1.1)
        )
        .padding(.vertical, 3)
    }

    // MARK: - Inline Multi-View `WorkspaceDatabase` Embed

    @ViewBuilder
    private var inlineDatabaseBlockView: some View {
        if let dbId = block.inlineDatabaseId,
           let customBuilder = callbacks.inlineDatabaseBuilder {
            customBuilder(dbId)
                .padding(.vertical, 4)
        } else if let store = callbacks.workspaceStore,
                  let dbId = block.inlineDatabaseId,
                  store.databases.contains(where: { $0.id == dbId }) {
            InlineDatabaseEmbedView(
                store: store,
                databaseId: dbId,
                availableNotes: callbacks.availableNotes,
                accentColor: callbacks.accentColor,
                maxHeight: 420,
                onOpenFullScreen: callbacks.onOpenDatabaseFullScreen
            )
            .padding(.vertical, 4)
        } else {
            inlineDatabasePlaceholderChooser
        }
    }

    private var inlineDatabasePlaceholderChooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(callbacks.accentColor)
                Text("Inline Multi-View Database")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if let store = callbacks.workspaceStore {
                    Button {
                        if let created = store.createDatabase(
                            title: block.text.isEmpty ? "Project Tracker" : block.text,
                            icon: "tablecells",
                            colorHex: "#007AFF",
                            defaultView: .table
                        ) {
                            callbacks.onMutateBlock(block.id) {
                                $0.inlineDatabaseId = created.id
                                $0.text = created.title
                            }
                        }
                    } label: {
                        Label("Create New Database", systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(callbacks.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let store = callbacks.workspaceStore, !store.databases.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.databases) { db in
                            Button {
                                callbacks.onMutateBlock(block.id) {
                                    $0.inlineDatabaseId = db.id
                                    $0.text = db.title
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: db.icon)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color(wsHex: db.colorHex))
                                    Text(db.title)
                                        .font(.system(size: 12, weight: .medium))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(BlockEditorTheme.pageCanvas(colorScheme), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                Text("Connect or create a structured Table / Kanban / Calendar / Gallery / Timeline database directly inside this page.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
        )
        .padding(.vertical, 4)
    }

    // MARK: - Study Excerpt, MindMap, TOC & Bookmark Cards

    private var studyExcerptEmbedView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "book.pages.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(wsHex: "#E5A900"))
                Text("MarginNote Study Excerpt")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let pageIdx = block.embeddedPageIndex {
                    Text("· Page \(pageIdx + 1)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(wsHex: "#E5A900"))
                }
                Spacer()
                if let excerptId = block.embeddedEntityId, let onJump = callbacks.onOpenStudyExcerpt {
                    Button {
                        onJump(excerptId, block.embeddedDocumentId, block.embeddedPageIndex)
                    } label: {
                        Label("Locate in Reader", systemImage: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(callbacks.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            editableTextRow(
                placeholder: "Excerpt quote from PDF / EPUB…",
                font: .system(size: baseBodySize - 0.5, weight: .regular, design: .serif)
            )

            if let comment = block.metadata["comment"], !comment.isEmpty {
                Text(comment)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(BlockEditorTheme.blockBackground(for: .yellow, scheme: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color(wsHex: "#E5A900").opacity(0.32), lineWidth: 0.8)
        )
        .padding(.vertical, 2)
    }

    private var mindMapEmbedView: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(wsHex: "#AF52DE").opacity(0.15))
                    .frame(width: 32, height: 32)
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(wsHex: "#AF52DE"))
            }

            VStack(alignment: .leading, spacing: 2) {
                editableTextRow(
                    placeholder: "Mind Map title…",
                    font: .system(size: baseBodySize - 0.5, weight: .semibold)
                )
                Text(block.metadata["summary"] ?? "XMind Structured Mind Map Reference")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let mapId = block.embeddedEntityId, let onOpenMap = callbacks.onOpenMindMap {
                Button {
                    onOpenMap(mapId)
                } label: {
                    Label("Open Map", systemImage: "arrow.up.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color(wsHex: "#AF52DE"))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(wsHex: "#AF52DE").opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
        .padding(.vertical, 2)
    }

    private var tableOfContentsBlockView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("TABLE OF CONTENTS")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }

            if callbacks.allHeadings.isEmpty {
                Text("Add Heading 1, 2, or 3 blocks to populate the table of contents automatically.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                ForEach(callbacks.allHeadings) { h in
                    Button {
                        callbacks.onScrollToHeading(h.id)
                    } label: {
                        Text(h.title)
                            .font(.system(size: 12.5, weight: h.level == 1 ? .semibold : .regular))
                            .foregroundStyle(.secondary)
                            .underline(color: .secondary.opacity(0.4))
                            .padding(.leading, CGFloat(max(0, h.level - 1)) * 14)
                            .padding(.vertical, 1.5)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme).opacity(0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.65)
        )
        .padding(.vertical, 3)
    }

    private var bookmarkBlockView: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(callbacks.accentColor)
                .frame(width: 30, height: 30)
                .background(callbacks.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 3) {
                editableTextRow(
                    placeholder: "Bookmark title",
                    font: .system(size: 13.5, weight: .semibold)
                )
                let urlBinding = Binding<String>(
                    get: { block.bookmarkURL ?? "" },
                    set: { next in callbacks.onMutateBlock(block.id) { $0.bookmarkURL = next } }
                )
                TextField("https://example.com", text: urlBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let raw = block.bookmarkURL,
               let url = URL(string: raw.contains("://") ? raw : "https://\(raw)"),
               !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(BlockEditorTheme.elevatedSurface(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.75)
        )
        .padding(.vertical, 2)
    }
}
