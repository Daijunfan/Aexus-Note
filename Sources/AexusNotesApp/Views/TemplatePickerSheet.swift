import SwiftUI
import AppKit
import AexusCore

/// Commercial Template Gallery with category segmented capsule filtering, instant hover-to-preview
/// live paper sheet, rich structural capability chips, and custom template creation studio.
public struct TemplatePickerSheet: View {
    public let templates: [NoteTemplate]
    public let onSelectTemplate: (NoteTemplate) -> Void
    public let onCreateCustomTemplate: (String, String, String) -> Void
    public let onCancel: () -> Void

    private enum GalleryFilter: String, Hashable {
        case all
        case builtIn
        case custom
    }

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var searchQuery: String = ""
    @State private var activeFilter: GalleryFilter = .all
    @State private var selectedTemplateId: UUID?
    @State private var hoveredTemplateId: UUID?
    @State private var isCreatingCustom: Bool = false
    @State private var customName: String = ""
    @State private var customIcon: String = "doc.text.fill"
    @State private var customDescription: String = ""
    @StateObject private var keyMonitor = TemplateGalleryKeyMonitor()
    @FocusState private var isTemplateSearchFocused: Bool

    private static let goldenAccentHex = AppleNotesTheme.defaultAccentHex
    private static let goldenAccent = AppleNotesTheme.goldenYellow

    private static let iconOptions: [String] = [
        "doc.text.fill", "person.2.fill", "sun.max.fill", "doc.richtext.fill",
        "book.closed.fill", "ladybug.fill", "calendar.badge.checkmark", "checklist",
        "lightbulb.fill", "briefcase.fill", "star.fill", "sparkles",
        "terminal.fill", "cpu.fill", "chart.bar.doc.horizontal.fill", "graduationcap.fill",
        "flowchart", "function"
    ]

    public init(
        templates: [NoteTemplate],
        onSelectTemplate: @escaping (NoteTemplate) -> Void,
        onCreateCustomTemplate: @escaping (String, String, String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.templates = templates
        self.onSelectTemplate = onSelectTemplate
        self.onCreateCustomTemplate = onCreateCustomTemplate
        self.onCancel = onCancel
        _selectedTemplateId = State(initialValue: templates.first?.id)
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            headerSection
            HairlineDivider(axis: .horizontal)

            Group {
                if isCreatingCustom {
                    customTemplateStudio
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else {
                    gallerySplitBody
                        .transition(.opacity)
                }
            }
            .animation(AexusMotion.panelSpring, value: isCreatingCustom)

            footerSection
        }
        .frame(width: 720, height: 490)
        .background(AexusTokens.warmCanvasBackdrop)
        .onChange(of: searchQuery) { resetFilteredSelection() }
        .onChange(of: activeFilter) { resetFilteredSelection() }
    }

    // MARK: - Header

    private var headerSection: some View {
        AexusModalHeaderBar(
            title: isCreatingCustom ? L10n.t("保存自定义模板", "Save Custom Template") : L10n.t("从模板新建笔记", "New Note from Template"),
            systemImage: isCreatingCustom ? "plus.rectangle.on.folder.fill" : "square.grid.2x2.fill",
            accentColor: Self.goldenAccent
        ) {
            if !isCreatingCustom {
                HStack(spacing: 10) {
                    AexusSegmentedControl(
                        selection: $activeFilter,
                        options: [
                            AexusSegmentOption(value: .all, title: L10n.t("全部", "All")),
                            AexusSegmentOption(value: .builtIn, title: L10n.t("内置", "Built-In")),
                            AexusSegmentOption(value: .custom, title: L10n.t("自定义", "Custom"))
                        ],
                        accentColor: Self.goldenAccent,
                        isCompact: true,
                        fillsWidth: true
                    )
                    .frame(width: 214)

                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(L10n.t("查找模板", "Search templates"), text: $searchQuery)
                            .textFieldStyle(.plain)
                            .focused($isTemplateSearchFocused)
                            .onSubmit { triggerPrimarySubmit() }
                            .onKeyPress(.downArrow) {
                                isTemplateSearchFocused = false
                                return moveKeyboardSelection(by: 0) ? .handled : .ignored
                            }
                        if !searchQuery.isEmpty {
                            Button { searchQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L10n.t("清除模板搜索", "Clear template search"))
                        }
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 9)
                    .frame(width: 146, height: 30)
                    .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
    }

    // MARK: - Split Gallery + Live Hover Paper Preview

    private var gallerySplitBody: some View {
        HStack(spacing: 0) {
            // Left: Responsive 2-Column Gallery Grid with Keyboard Auto-Scroll
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        let builtIns = filteredTemplates.filter(\.isBuiltIn)
                        let customs = filteredTemplates.filter { !$0.isBuiltIn }

                        if activeFilter != .custom && !builtIns.isEmpty {
                            templateSection(title: L10n.t("内置", "Built-In"), items: builtIns)
                        }

                        if activeFilter != .builtIn && !customs.isEmpty {
                            templateSection(title: L10n.t("我的模板", "My Templates"), items: customs)
                        }

                        if filteredTemplates.isEmpty {
                            emptyGalleryState
                        }
                    }
                    .padding(18)
                }
                .onChange(of: selectedTemplateId) { _, nextId in
                    guard let nextId else { return }
                    withAnimation(AexusMotion.snappySpring) {
                        scrollProxy.scrollTo(nextId, anchor: .center)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                keyMonitor.install { step in
                    guard !isCreatingCustom else { return false }
                    return moveKeyboardSelection(by: step)
                }
            }
            .onDisappear {
                keyMonitor.tearDown()
            }

            HairlineDivider(axis: .vertical)

            // Right: Live Paper Preview Sheet (updates smoothly on hover OR selection)
            livePaperPreviewPane
                .frame(width: 286)
                .background(AexusTokens.sidebarSurface)
        }
    }

    private func templateSection(title: String, items: [NoteTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if activeFilter == .all {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                spacing: 12
            ) {
                ForEach(items) { template in
                    let isSelected = (selectedTemplate?.id == template.id)
                    let isHovered = (hoveredTemplateId == template.id)

                    TemplateGalleryCard(
                        template: template,
                        accentColor: Self.goldenAccent,
                        accentHex: Self.goldenAccentHex,
                        isSelected: isSelected,
                        isHovered: isHovered,
                        onHoverChanged: { hovering in
                            withAnimation(AexusMotion.microHover) {
                                if hovering {
                                    hoveredTemplateId = template.id
                                } else if hoveredTemplateId == template.id {
                                    hoveredTemplateId = nil
                                }
                            }
                        },
                        onSelect: {
                            withAnimation(AexusMotion.snappySpring) {
                                selectedTemplateId = template.id
                            }
                        },
                        onUseImmediately: {
                            selectedTemplateId = template.id
                            onSelectTemplate(template)
                        }
                    )
                    .id(template.id)
                }
            }
        }
    }

    private var emptyGalleryState: some View {
        VStack(spacing: 12) {
            AexusHeroIconBadge(
                systemImage: activeFilter == .custom && searchQuery.isEmpty ? "plus.rectangle.on.folder" : "doc.text.magnifyingglass",
                accentColor: Self.goldenAccent,
                size: 48,
                iconSize: 21
            )

            Text(
                activeFilter == .custom && searchQuery.isEmpty
                    ? L10n.t("暂无自定义模板", "No Custom Templates")
                    : L10n.t("没有匹配的模板", "No Matching Templates")
            )
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(AexusTokens.primaryInk)

            Text(
                activeFilter == .custom && searchQuery.isEmpty
                    ? L10n.t("可将当前笔记保存为模板。", "Save the current note as a reusable template.")
                    : L10n.t("试试其他关键词。", "Try a different search keyword.")
            )
            .font(.system(size: 12))
            .foregroundStyle(AexusTokens.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 280)

            if activeFilter == .custom && searchQuery.isEmpty {
                AexusCapsuleButton(
                    L10n.t("将当前笔记存为模板…", "Save Current Note as Template…"),
                    systemImage: "plus",
                    variant: .tinted(accent: Self.goldenAccent),
                    isCompact: true
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        isCreatingCustom = true
                    }
                }
            } else if !searchQuery.isEmpty {
                AexusCapsuleButton(
                    L10n.t("清除搜索", "Clear Search"),
                    systemImage: "xmark.circle",
                    variant: .secondary,
                    isCompact: true
                ) {
                    searchQuery = ""
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
    }

    // MARK: - Live Paper Sheet Preview

    @ViewBuilder
    private var livePaperPreviewPane: some View {
        if let template = previewedTemplate {
            VStack(alignment: .leading, spacing: 10) {
                Text(template.name)
                    .font(.headline)
                    .lineLimit(1)

                if !template.description.isEmpty {
                    Text(template.description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(AexusTokens.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Miniature Paper Sheet Canvas
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(template.document.segments) { segment in
                            templatePreviewSegment(segment, attachments: template.attachments ?? [])
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                        .fill(AexusTokens.canvasPaper)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                        .strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.05), radius: 6, x: 0, y: 2)

                HStack(spacing: 8) {
                    AexusShortcutKeycaps(["↑", "↓"], fontSize: 9.5)
                    Text(L10n.t("浏览", "Browse"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                    Spacer()
                    AexusShortcutKeycaps(["↩"], fontSize: 9.5)
                    Text(L10n.t("创建", "Create"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(AexusTokens.tertiaryInk)
                }
                .padding(.top, 2)
            }
            .padding(16)
            .animation(AexusMotion.microHover, value: template.id)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(AexusTokens.tertiaryInk)
                Text(L10n.t("选择模板以预览", "Select a template to preview"))
                    .font(.system(size: 12))
                    .foregroundStyle(AexusTokens.secondaryInk)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func templatePreviewSegment(_ segment: DocumentSegment, attachments: [Attachment]) -> some View {
        switch segment {
        case .richText(_, let paragraphs):
            ForEach(paragraphs) { paragraph in
                let text = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    switch paragraph.style {
                    case .title:
                        Text(text)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(AexusTokens.primaryInk)
                            .padding(.bottom, 2)
                    case .heading:
                        Text(text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)
                            .padding(.top, 4)
                    case .subheading:
                        Text(text)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AexusTokens.secondaryInk)
                    case .checklist:
                        HStack(spacing: 5.5) {
                            Image(systemName: paragraph.isChecked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 10))
                                .foregroundStyle(Self.goldenAccent)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }
                    case .bulletList, .dashedList:
                        HStack(alignment: .top, spacing: 5) {
                            Text("•")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(Self.goldenAccent)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }
                    case .numberedList:
                        HStack(alignment: .top, spacing: 5) {
                            Text("1.")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Self.goldenAccent)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }
                    case .blockQuote:
                        HStack(spacing: 6) {
                            Capsule()
                                .fill(Self.goldenAccent)
                                .frame(width: 2.5)
                            Text(text)
                                .font(.system(size: 10.5))
                                .italic()
                                .foregroundStyle(AexusTokens.secondaryInk)
                        }
                        .padding(.vertical, 1)
                    case .monostyled:
                        Text(text)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    case .body:
                        Text(text)
                            .font(.system(size: 10.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                    }
                }
            }

        case .table(_, let data):
            VStack(spacing: 1) {
                ForEach(Array(data.rows.prefix(4).enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 1) {
                        ForEach(Array(row.prefix(4).enumerated()), id: \.offset) { _, cell in
                            Text(cell.isEmpty ? "—" : cell)
                                .font(.system(size: 8.5, weight: rIdx == 0 && data.hasHeaderRow ? .semibold : .regular))
                                .foregroundStyle(rIdx == 0 && data.hasHeaderRow ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    rIdx == 0 && data.hasHeaderRow
                                        ? Self.goldenAccent.opacity(0.16)
                                        : AexusTokens.subtleControlFill
                                )
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(AexusTokens.hairline, lineWidth: 0.6)
            )
            .padding(.vertical, 3)

        case .divider:
            HairlineDivider(axis: .horizontal)
                .padding(.vertical, 3)

        case .sketch:
            previewEmbeddedChip(title: L10n.t("手绘", "Sketch"), icon: "scribble.variable")

        case .audio:
            previewEmbeddedChip(title: L10n.t("录音", "Audio"), icon: "waveform")

        case .attachment(_, let attachmentId, _):
            previewEmbeddedChip(title: attachments.first { $0.id == attachmentId }?.filename ?? L10n.t("附件", "Attachment"), icon: "paperclip")

        case .bookmark(_, let url, let title, _):
            previewEmbeddedChip(title: title ?? url, icon: "link")

        case .database(_, _, let preferredViewType):
            let viewType = preferredViewType ?? .board
            let viewLabel = localizedDatabaseViewName(viewType)
            previewEmbeddedChip(title: L10n.t("数据库 · \(viewLabel)", "Database · \(viewLabel)"), icon: viewType.iconName)

        case .drawioDiagram(_, _, let caption):
            let fallbackCaption = L10n.t("节点流图", "Node Flow")
            let resolvedCaption = (caption?.isEmpty == false) ? (caption ?? fallbackCaption) : fallbackCaption
            previewEmbeddedChip(title: resolvedCaption, icon: "flowchart")

        case .latex(_, let expression):
            previewEmbeddedChip(title: expression.isEmpty ? L10n.t("LaTeX 公式", "LaTeX Formula") : expression, icon: "function")
        }
    }

    private func localizedDatabaseViewName(_ viewType: DatabaseViewType) -> String {
        switch viewType {
        case .list: return L10n.t("列表", "List")
        case .board: return L10n.t("看板", "Board")
        case .table: return L10n.t("表格", "Table")
        case .calendar: return L10n.t("日历", "Calendar")
        case .gallery: return L10n.t("画廊", "Gallery")
        }
    }

    private func previewEmbeddedChip(title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Self.goldenAccent)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AexusTokens.primaryInk)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(Self.goldenAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    // MARK: - Custom Template Studio Form

    private var customTemplateStudio: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 20) {
                AexusGlassCard(accentColor: Self.goldenAccent) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("模板名称", "Template Name"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)
                            AexusStyledInputField(
                                L10n.t("例如：每周研发同步", "e.g., Weekly Engineering Sync"),
                                text: $customName,
                                leadingIcon: "doc.text",
                                accentColor: Self.goldenAccent
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("简介", "Description"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)
                            AexusStyledInputField(
                                L10n.t("选填，将显示在模板列表中", "Optional summary shown in gallery"),
                                text: $customDescription,
                                leadingIcon: "text.alignleft",
                                accentColor: Self.goldenAccent
                            )
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.t("图标", "Icon"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusSymbolGridPicker(
                                symbols: Self.iconOptions,
                                selection: $customIcon,
                                accentColor: Self.goldenAccent,
                                accentHex: Self.goldenAccentHex,
                                columnsCount: 9,
                                cellSize: 36
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                // Live Card Preview on the Right
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("卡片预览", "CARD PREVIEW"))
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(AexusTokens.tertiaryInk)

                    AexusGlassCard(isHighlighted: true, accentColor: Self.goldenAccent) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                AexusHeroIconBadge(
                                    systemImage: customIcon,
                                    accentColor: Self.goldenAccent,
                                    size: 34,
                                    iconSize: 15,
                                    showAmbientGlow: false
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("未命名模板", "Untitled Template") : customName)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(AexusTokens.primaryInk)
                                        .lineLimit(1)
                                    Text(L10n.t("自定义模板", "Custom Template"))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Self.goldenAccent)
                                }
                            }

                            Text(
                                customDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? L10n.t("保存当前笔记的内容和结构。", "Saves the current note's content and structure.")
                                    : customDescription
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(width: 240)
            }
            .padding(22)
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        AexusModalFooterBar {
            if isCreatingCustom {
                AexusCapsuleButton(
                    L10n.t("返回模板库", "Back to Gallery"),
                    systemImage: "chevron.left",
                    variant: .ghost,
                    tooltip: L10n.t("返回模板库", "Back to template gallery")
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        isCreatingCustom = false
                    }
                }
            } else {
                AexusCapsuleButton(
                    L10n.t("将当前笔记存为模板…", "Save Note as Template…"),
                    systemImage: "plus.rectangle.on.folder",
                    variant: .secondary,
                    tooltip: L10n.t("将当前笔记存为模板", "Save current note as a template")
                ) {
                    withAnimation(AexusMotion.panelSpring) {
                        isCreatingCustom = true
                    }
                }
            }
        } trailing: {
            HStack(spacing: 10) {
                ZStack {
                    Button("") { onCancel() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button("") { triggerPrimarySubmit() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                AexusCapsuleButton(
                    L10n.t("取消", "Cancel"),
                    shortcutHint: "Esc",
                    variant: .ghost,
                    tooltip: L10n.t("关闭模板库", "Close template gallery")
                ) {
                    onCancel()
                }

                if isCreatingCustom {
                    let isNameEmpty = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    AexusCapsuleButton(
                        L10n.t("保存模板", "Save Template"),
                        systemImage: "checkmark",
                        shortcutHint: "↩",
                        variant: .primary(accent: Self.goldenAccent, accentHex: Self.goldenAccentHex),
                        isDisabled: isNameEmpty,
                        tooltip: L10n.t("将模板保存至模板库", "Save template to gallery")
                    ) {
                        saveCustomTemplate()
                    }
                } else {
                    AexusCapsuleButton(
                        L10n.t("使用模板", "Use Template"),
                        systemImage: "plus.circle.fill",
                        shortcutHint: "↩",
                        variant: .primary(accent: Self.goldenAccent, accentHex: Self.goldenAccentHex),
                        isDisabled: selectedTemplate == nil,
                        tooltip: L10n.t("用选中的模板创建笔记", "Create a note from the selected template")
                    ) {
                        if let selected = selectedTemplate {
                            onSelectTemplate(selected)
                        }
                    }
                }
            }
        }
    }

    // MARK: - State Resolution

    private func resetFilteredSelection() {
        hoveredTemplateId = nil
        selectedTemplateId = orderedDisplayedTemplates.first?.id
    }

    private func triggerPrimarySubmit() {
        if isCreatingCustom {
            saveCustomTemplate()
        } else if let selected = selectedTemplate {
            onSelectTemplate(selected)
        }
    }

    private func saveCustomTemplate() {
        let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDesc = customDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }
        onCreateCustomTemplate(trimmedName, customIcon, trimmedDesc)
        customName = ""
        customDescription = ""
        withAnimation(AexusMotion.panelSpring) {
            isCreatingCustom = false
        }
    }

    private var filteredTemplates: [NoteTemplate] {
        let byCategory: [NoteTemplate]
        switch activeFilter {
        case .all:
            byCategory = templates
        case .builtIn:
            byCategory = templates.filter(\.isBuiltIn)
        case .custom:
            byCategory = templates.filter { !$0.isBuiltIn }
        }

        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return byCategory }
        return byCategory.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.description.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var selectedTemplate: NoteTemplate? {
        if let id = selectedTemplateId, let found = filteredTemplates.first(where: { $0.id == id }) {
            return found
        }
        return filteredTemplates.first
    }

    private var previewedTemplate: NoteTemplate? {
        if let hid = hoveredTemplateId, let hovered = filteredTemplates.first(where: { $0.id == hid }) {
            return hovered
        }
        return selectedTemplate
    }

    private func moveKeyboardSelection(by delta: Int) -> Bool {
        let ordered = orderedDisplayedTemplates
        guard !ordered.isEmpty else { return false }
        let currentIdx = selectedTemplate.flatMap { sel in ordered.firstIndex(where: { $0.id == sel.id }) } ?? 0
        let nextIdx = min(max(0, currentIdx + delta), ordered.count - 1)
        guard nextIdx != currentIdx else { return true }
        withAnimation(AexusMotion.snappySpring) {
            hoveredTemplateId = nil
            selectedTemplateId = ordered[nextIdx].id
        }
        return true
    }

    private var orderedDisplayedTemplates: [NoteTemplate] {
        var result: [NoteTemplate] = []
        if activeFilter != .custom {
            result.append(contentsOf: filteredTemplates.filter(\.isBuiltIn))
        }
        if activeFilter != .builtIn {
            result.append(contentsOf: filteredTemplates.filter { !$0.isBuiltIn })
        }
        return result
    }
}

@MainActor
private final class TemplateGalleryKeyMonitor: ObservableObject {
    private var monitor: Any?

    func install(onMove: @escaping (Int) -> Bool) {
        tearDown()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if NSApp.keyWindow?.firstResponder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 126: // Up arrow
                return onMove(-1) ? nil : event
            case 125: // Down arrow
                return onMove(1) ? nil : event
            default:
                return event
            }
        }
    }

    func tearDown() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

// MARK: - Template Gallery Card Tile

private struct TemplateGalleryCard: View {
    let template: NoteTemplate
    let accentColor: Color
    let accentHex: String
    let isSelected: Bool
    let isHovered: Bool
    let onHoverChanged: (Bool) -> Void
    let onSelect: () -> Void
    let onUseImmediately: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared

    var body: some View {
        let _ = l10n.language
        Button {
            if NSApp.currentEvent?.clickCount == 2 {
                onUseImmediately()
            } else {
                onSelect()
            }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? accentColor : accentColor.opacity(0.15))
                            .frame(width: 32, height: 32)

                        Image(systemName: template.icon.isEmpty ? "doc.text.fill" : template.icon)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(
                                isSelected
                                    ? AppleNotesTheme.contrastingForeground(forAccentHex: accentHex)
                                    : accentColor
                            )
                    }

                    Text(template.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AexusTokens.primaryInk)
                        .lineLimit(2)

                    Spacer(minLength: 0)
                }

                Text(template.description)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AexusTokens.secondaryInk)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md + 1, style: .continuous)
                    .fill(
                        isSelected
                            ? AexusTokens.selectedFill(accent: accentColor)
                            : (isHovered ? AexusTokens.hoverFill : AexusTokens.elevatedCard)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AexusTokens.Radius.md + 1, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? accentColor
                            : (isHovered ? accentColor.opacity(0.42) : AexusTokens.glassBorder),
                        lineWidth: isSelected ? 1.75 : (isHovered ? 1.0 : 0.75)
                    )
            )
            .shadow(
                color: Color.black.opacity(isHovered || isSelected ? 0.08 : 0.03),
                radius: isHovered ? 6 : 4,
                x: 0,
                y: isHovered ? 2 : 1.5
            )
            .animation(AexusMotion.microHover, value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md + 1, style: .continuous))
        }
        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: AexusTokens.Radius.md + 1))
        .aexusPointingHand()
        .onHover(perform: onHoverChanged)
        .accessibilityLabel(template.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(L10n.t("\(template.name) · 单击预览，双击创建", "\(template.name) · Click to preview, double-click to create"))
    }
}
