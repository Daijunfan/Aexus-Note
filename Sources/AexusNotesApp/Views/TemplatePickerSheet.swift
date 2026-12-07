import SwiftUI
import AppKit
import AexusCore

public struct TemplatePickerSheet: View {
    public let templates: [NoteTemplate]; public let onSelectTemplate: (NoteTemplate) -> Void
    public let onCreateCustomTemplate: (String, String, String) -> Void; public let onCancel: () -> Void
    private enum GalleryFilter: String, Hashable { case all, builtIn, custom }

    @State private var searchQuery = ""; @State private var activeFilter: GalleryFilter = .all
    @State private var selectedTemplateId: UUID?; @State private var hoveredTemplateId: UUID?
    @State private var isCreatingCustom = false; @State private var customName = ""
    @State private var customIcon = "doc.text.fill"; @State private var customDescription = ""
    @StateObject private var keyMonitor = TemplateGalleryKeyMonitor(); @FocusState private var isTemplateSearchFocused: Bool
    private static let accentHex = AppleNotesTheme.defaultAccentHex; private static let accent = AppleNotesTheme.goldenYellow
    private static let iconOptions = [
        "doc.text.fill", "person.2.fill", "sun.max.fill", "doc.richtext.fill", "book.closed.fill", "ladybug.fill",
        "calendar.badge.checkmark", "checklist", "lightbulb.fill", "briefcase.fill", "star.fill", "sparkles",
        "terminal.fill", "cpu.fill", "chart.bar.doc.horizontal.fill", "graduationcap.fill", "flowchart", "function"
    ]

    public init(
        templates: [NoteTemplate], onSelectTemplate: @escaping (NoteTemplate) -> Void,
        onCreateCustomTemplate: @escaping (String, String, String) -> Void, onCancel: @escaping () -> Void
    ) {
        self.templates = templates; self.onSelectTemplate = onSelectTemplate
        self.onCreateCustomTemplate = onCreateCustomTemplate; self.onCancel = onCancel
        _selectedTemplateId = State(initialValue: templates.first?.id)
    }

    public var body: some View {
        VStack(spacing: 0) {
            AexusModalHeaderBar(
                title: isCreatingCustom ? L10n.t("保存自定义模板", "Save Custom Template") : L10n.t("从模板新建笔记", "New Note from Template"),
                systemImage: isCreatingCustom ? "plus.rectangle.on.folder.fill" : "square.grid.2x2.fill", accentColor: Self.accent
            ) {
                if !isCreatingCustom {
                    HStack(spacing: 10) {
                        AexusSegmentedControl(selection: $activeFilter, options: [
                            AexusSegmentOption(value: .all, title: L10n.t("全部", "All")),
                            AexusSegmentOption(value: .builtIn, title: L10n.t("内置", "Built-In")),
                            AexusSegmentOption(value: .custom, title: L10n.t("自定义", "Custom"))
                        ], accentColor: Self.accent, isCompact: true, fillsWidth: true).frame(width: 214)
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField(L10n.t("查找模板", "Search templates"), text: $searchQuery).textFieldStyle(.plain).focused($isTemplateSearchFocused)
                                .onSubmit { triggerPrimarySubmit() }
                                .onKeyPress(.downArrow) { isTemplateSearchFocused = false; return moveKeyboardSelection(by: 0) ? .handled : .ignored }
                            if !searchQuery.isEmpty {
                                Button { searchQuery = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.borderless).accessibilityLabel(L10n.t("清除模板搜索", "Clear template search"))
                            }
                        }.font(.system(size: 13)).padding(.horizontal, 9).frame(width: 146, height: 30)
                            .background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            HairlineDivider(axis: .horizontal)
            Group { if isCreatingCustom { customTemplateStudio } else { gallerySplitBody } }.animation(AexusMotion.panelSpring, value: isCreatingCustom)
            footerSection
        }
        .frame(width: 720, height: 490).background(AexusTokens.warmCanvasBackdrop)
        .onChange(of: searchQuery) { hoveredTemplateId = nil; selectedTemplateId = orderedDisplayedTemplates.first?.id }
        .onChange(of: activeFilter) { hoveredTemplateId = nil; selectedTemplateId = orderedDisplayedTemplates.first?.id }
    }

    private var gallerySplitBody: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        let builtIns = filteredTemplates.filter(\.isBuiltIn), customs = filteredTemplates.filter { !$0.isBuiltIn }
                        if activeFilter != .custom && !builtIns.isEmpty { templateSection(L10n.t("内置", "Built-In"), items: builtIns) }
                        if activeFilter != .builtIn && !customs.isEmpty { templateSection(L10n.t("我的模板", "My Templates"), items: customs) }
                        if filteredTemplates.isEmpty { emptyGalleryState }
                    }.padding(18)
                }.onChange(of: selectedTemplateId) { _, id in if let id { withAnimation(AexusMotion.snappySpring) { proxy.scrollTo(id, anchor: .center) } } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { keyMonitor.install { !isCreatingCustom && moveKeyboardSelection(by: $0) } }
            .onDisappear { keyMonitor.tearDown() }
            HairlineDivider(axis: .vertical)
            livePaperPreviewPane.frame(width: 286).background(AexusTokens.sidebarSurface)
        }
    }

    private func templateSection(_ title: String, items: [NoteTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if activeFilter == .all { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(items) { t in
                    let isSel = selectedTemplate?.id == t.id, isHov = hoveredTemplateId == t.id, shape = RoundedRectangle(cornerRadius: AexusTokens.Radius.md + 1, style: .continuous)
                    Button {
                        if NSApp.currentEvent?.clickCount == 2 { selectedTemplateId = t.id; onSelectTemplate(t) }
                        else { withAnimation(AexusMotion.snappySpring) { selectedTemplateId = t.id } }
                    } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 9) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSel ? Self.accent : Self.accent.opacity(0.15)).frame(width: 32, height: 32)
                                    Image(systemName: t.icon.isEmpty ? "doc.text.fill" : t.icon).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(isSel ? AppleNotesTheme.contrastingForeground(forAccentHex: Self.accentHex) : Self.accent)
                                }
                                Text(t.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(2); Spacer(minLength: 0)
                            }
                            Text(t.description).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(2).frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                        }.padding(12)
                        .background(shape.fill(isSel ? AexusTokens.selectedFill(accent: Self.accent) : (isHov ? AexusTokens.hoverFill : AexusTokens.elevatedCard)))
                        .overlay(shape.strokeBorder(isSel ? Self.accent : (isHov ? Self.accent.opacity(0.42) : AexusTokens.glassBorder), lineWidth: isSel ? 1.75 : (isHov ? 1 : 0.75)))
                        .shadow(color: .black.opacity(isHov || isSel ? 0.08 : 0.03), radius: isHov ? 6 : 4, y: isHov ? 2 : 1.5).contentShape(shape)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: AexusTokens.Radius.md + 1)).aexusPointingHand()
                    .onHover { h in if h { hoveredTemplateId = t.id } else if hoveredTemplateId == t.id { hoveredTemplateId = nil } }
                    .accessibilityLabel(t.name).accessibilityAddTraits(isSel ? .isSelected : [])
                    .help(L10n.t("\(t.name) · 单击预览，双击创建", "\(t.name) · Click to preview, double-click to create")).id(t.id)
                }
            }
        }
    }

    private var emptyGalleryState: some View {
        let isEmptyCustom = activeFilter == .custom && searchQuery.isEmpty
        return VStack(spacing: 12) {
            AexusHeroIconBadge(systemImage: isEmptyCustom ? "plus.rectangle.on.folder" : "doc.text.magnifyingglass", accentColor: Self.accent, size: 48, iconSize: 21)
            Text(isEmptyCustom ? L10n.t("暂无自定义模板", "No Custom Templates") : L10n.t("没有匹配的模板", "No Matching Templates")).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
            Text(isEmptyCustom ? L10n.t("可将当前笔记保存为模板。", "Save the current note as a reusable template.") : L10n.t("试试其他关键词。", "Try a different search keyword.")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk).multilineTextAlignment(.center).frame(maxWidth: 280)
            if isEmptyCustom { AexusCapsuleButton(L10n.t("将当前笔记存为模板…", "Save Current Note as Template…"), systemImage: "plus", variant: .tinted(accent: Self.accent), isCompact: true) { withAnimation(AexusMotion.panelSpring) { isCreatingCustom = true } } }
            else if !searchQuery.isEmpty { AexusCapsuleButton(L10n.t("清除搜索", "Clear Search"), systemImage: "xmark.circle", variant: .secondary, isCompact: true) { searchQuery = "" } }
        }.frame(maxWidth: .infinity).padding(.vertical, 54)
    }

    @ViewBuilder
    private var livePaperPreviewPane: some View {
        if let t = previewedTemplate {
            VStack(alignment: .leading, spacing: 10) {
                Text(t.name).font(.headline).lineLimit(1)
                if !t.description.isEmpty { Text(t.description).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk).fixedSize(horizontal: false, vertical: true) }
                ScrollView { VStack(alignment: .leading, spacing: 6) { ForEach(t.document.segments) { previewSegment($0, attachments: t.attachments ?? []) } }.padding(14).frame(maxWidth: .infinity, alignment: .leading) }
                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).fill(AexusTokens.canvasPaper))
                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(AexusTokens.glassBorder, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
                HStack(spacing: 8) {
                    AexusShortcutKeycaps(["↑", "↓"], fontSize: 9.5); Text(L10n.t("浏览", "Browse")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(AexusTokens.tertiaryInk); Spacer()
                    AexusShortcutKeycaps(["↩"], fontSize: 9.5); Text(L10n.t("创建", "Create")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(AexusTokens.tertiaryInk)
                }.padding(.top, 2)
            }.padding(16)
        } else {
            VStack(spacing: 8) { Image(systemName: "doc.richtext").font(.system(size: 28, weight: .light)).foregroundStyle(AexusTokens.tertiaryInk); Text(L10n.t("选择模板以预览", "Select a template to preview")).font(.system(size: 12)).foregroundStyle(AexusTokens.secondaryInk) }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func previewSegment(_ segment: DocumentSegment, attachments: [Attachment]) -> some View {
        switch segment {
        case .richText(_, let paragraphs):
            ForEach(paragraphs) { p in
                let text = p.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    switch p.style {
                    case .title: Text(text).font(.system(size: 13.5, weight: .bold)).foregroundStyle(AexusTokens.primaryInk).padding(.bottom, 2)
                    case .heading: Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).padding(.top, 4)
                    case .subheading: Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(AexusTokens.secondaryInk)
                    case .checklist: HStack(spacing: 5.5) { Image(systemName: p.isChecked ? "checkmark.circle.fill" : "circle").font(.system(size: 10)).foregroundStyle(Self.accent); Text(text).font(.system(size: 10.5)).foregroundStyle(AexusTokens.secondaryInk) }
                    case .bulletList, .dashedList: HStack(alignment: .top, spacing: 5) { Text("•").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Self.accent); Text(text).font(.system(size: 10.5)).foregroundStyle(AexusTokens.secondaryInk) }
                    case .numberedList: HStack(alignment: .top, spacing: 5) { Text("1.").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(Self.accent); Text(text).font(.system(size: 10.5)).foregroundStyle(AexusTokens.secondaryInk) }
                    case .blockQuote: HStack(spacing: 6) { Capsule().fill(Self.accent).frame(width: 2.5); Text(text).font(.system(size: 10.5)).italic().foregroundStyle(AexusTokens.secondaryInk) }.padding(.vertical, 1)
                    case .monostyled: Text(text).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(AexusTokens.secondaryInk).padding(6).frame(maxWidth: .infinity, alignment: .leading).background(AexusTokens.subtleControlFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    case .body: Text(text).font(.system(size: 10.5)).foregroundStyle(AexusTokens.secondaryInk)
                    }
                }
            }
        case .table(_, let data):
            VStack(spacing: 1) {
                ForEach(Array(data.rows.prefix(4).enumerated()), id: \.offset) { rIdx, row in
                    let hdr = rIdx == 0 && data.hasHeaderRow
                    HStack(spacing: 1) {
                        ForEach(Array(row.prefix(4).enumerated()), id: \.offset) { _, cell in
                            Text(cell.isEmpty ? "—" : cell).font(.system(size: 8.5, weight: hdr ? .semibold : .regular))
                                .foregroundStyle(hdr ? AexusTokens.primaryInk : AexusTokens.secondaryInk).lineLimit(1)
                                .padding(.horizontal, 5).padding(.vertical, 3.5).frame(maxWidth: .infinity, alignment: .leading)
                                .background(hdr ? Self.accent.opacity(0.16) : AexusTokens.subtleControlFill)
                        }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.6)).padding(.vertical, 3)
        case .divider: HairlineDivider(axis: .horizontal).padding(.vertical, 3)
        case .sketch: previewChip(L10n.t("手绘", "Sketch"), "scribble.variable")
        case .audio: previewChip(L10n.t("录音", "Audio"), "waveform")
        case .attachment(_, let id, _): previewChip(attachments.first { $0.id == id }?.filename ?? L10n.t("附件", "Attachment"), "paperclip")
        case .bookmark(_, let url, let title, _): previewChip(title ?? url, "link")
        case .database(_, _, let pref):
            let vt = pref ?? .board
            let lbl: String = switch vt { case .list: L10n.t("列表", "List"); case .board: L10n.t("看板", "Board"); case .table: L10n.t("表格", "Table"); case .calendar: L10n.t("日历", "Calendar"); case .gallery: L10n.t("画廊", "Gallery") }
            previewChip(L10n.t("数据库 · \(lbl)", "Database · \(lbl)"), vt.iconName)
        case .drawioDiagram(_, _, let cap): previewChip((cap?.isEmpty == false ? cap : nil) ?? L10n.t("节点流图", "Node Flow"), "flowchart")
        case .latex(_, let expr): previewChip(expr.isEmpty ? L10n.t("LaTeX 公式", "LaTeX Formula") : expr, "function")
        }
    }

    private func previewChip(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(Self.accent)
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
        }.padding(.horizontal, 7).padding(.vertical, 3.5).background(Self.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private var customTemplateStudio: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 20) {
                AexusGlassCard(accentColor: Self.accent) {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) { Text(L10n.t("模板名称", "Template Name")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk); AexusStyledInputField(L10n.t("例如：每周研发同步", "e.g., Weekly Engineering Sync"), text: $customName, leadingIcon: "doc.text", accentColor: Self.accent) }
                        VStack(alignment: .leading, spacing: 6) { Text(L10n.t("简介", "Description")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk); AexusStyledInputField(L10n.t("选填，将显示在模板列表中", "Optional summary shown in gallery"), text: $customDescription, leadingIcon: "text.alignleft", accentColor: Self.accent) }
                        VStack(alignment: .leading, spacing: 8) { Text(L10n.t("图标", "Icon")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk); AexusSymbolGridPicker(symbols: Self.iconOptions, selection: $customIcon, accentColor: Self.accent, accentHex: Self.accentHex, columnsCount: 9, cellSize: 36) }
                    }
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("卡片预览", "CARD PREVIEW")).font(.system(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(AexusTokens.tertiaryInk)
                    AexusGlassCard(isHighlighted: true, accentColor: Self.accent) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                AexusHeroIconBadge(systemImage: customIcon, accentColor: Self.accent, size: 34, iconSize: 15, showAmbientGlow: false)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("未命名模板", "Untitled Template") : customName).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk).lineLimit(1)
                                    Text(L10n.t("自定义模板", "Custom Template")).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Self.accent)
                                }
                            }
                            Text(customDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.t("保存当前笔记的内容和结构。", "Saves the current note's content and structure.") : customDescription).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.frame(width: 240)
            }.padding(22)
        }
    }

    private var footerSection: some View {
        AexusModalFooterBar {
            if isCreatingCustom { AexusCapsuleButton(L10n.t("返回模板库", "Back to Gallery"), systemImage: "chevron.left", variant: .ghost, tooltip: L10n.t("返回模板库", "Back to template gallery")) { withAnimation(AexusMotion.panelSpring) { isCreatingCustom = false } } }
            else { AexusCapsuleButton(L10n.t("将当前笔记存为模板…", "Save Note as Template…"), systemImage: "plus.rectangle.on.folder", variant: .secondary, tooltip: L10n.t("将当前笔记存为模板", "Save current note as a template")) { withAnimation(AexusMotion.panelSpring) { isCreatingCustom = true } } }
        } trailing: {
            HStack(spacing: 10) {
                ZStack { Button("") { onCancel() }.buttonStyle(.plain).keyboardShortcut(.cancelAction); Button("") { triggerPrimarySubmit() }.buttonStyle(.plain).keyboardShortcut(.defaultAction) }.opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
                AexusCapsuleButton(L10n.t("取消", "Cancel"), shortcutHint: "Esc", variant: .ghost, tooltip: L10n.t("关闭模板库", "Close template gallery"), action: onCancel)
                if isCreatingCustom { AexusCapsuleButton(L10n.t("保存模板", "Save Template"), systemImage: "checkmark", shortcutHint: "↩", variant: .primary(accent: Self.accent, accentHex: Self.accentHex), isDisabled: customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, tooltip: L10n.t("将模板保存至模板库", "Save template to gallery"), action: saveCustomTemplate) }
                else { AexusCapsuleButton(L10n.t("使用模板", "Use Template"), systemImage: "plus.circle.fill", shortcutHint: "↩", variant: .primary(accent: Self.accent, accentHex: Self.accentHex), isDisabled: selectedTemplate == nil, tooltip: L10n.t("用选中的模板创建笔记", "Create a note from the selected template")) { if let sel = selectedTemplate { onSelectTemplate(sel) } } }
            }
        }
    }

    private func triggerPrimarySubmit() { if isCreatingCustom { saveCustomTemplate() } else if let sel = selectedTemplate { onSelectTemplate(sel) } }
    private func saveCustomTemplate() {
        let n = customName.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty else { return }
        onCreateCustomTemplate(n, customIcon, customDescription.trimmingCharacters(in: .whitespacesAndNewlines))
        customName = ""; customDescription = ""; withAnimation(AexusMotion.panelSpring) { isCreatingCustom = false }
    }
    private var filteredTemplates: [NoteTemplate] {
        let base = activeFilter == .all ? templates : templates.filter { activeFilter == .builtIn ? $0.isBuiltIn : !$0.isBuiltIn }, q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.description.localizedCaseInsensitiveContains(q) }
    }
    private var orderedDisplayedTemplates: [NoteTemplate] { (activeFilter != .custom ? filteredTemplates.filter(\.isBuiltIn) : []) + (activeFilter != .builtIn ? filteredTemplates.filter { !$0.isBuiltIn } : []) }
    private var selectedTemplate: NoteTemplate? { selectedTemplateId.flatMap { id in filteredTemplates.first { $0.id == id } } ?? filteredTemplates.first }
    private var previewedTemplate: NoteTemplate? { hoveredTemplateId.flatMap { id in filteredTemplates.first { $0.id == id } } ?? selectedTemplate }
    private func moveKeyboardSelection(by delta: Int) -> Bool {
        let ordered = orderedDisplayedTemplates; guard !ordered.isEmpty else { return false }
        let cur = selectedTemplate.flatMap { s in ordered.firstIndex { $0.id == s.id } } ?? 0, next = min(max(0, cur + delta), ordered.count - 1); guard next != cur else { return true }
        withAnimation(AexusMotion.snappySpring) { hoveredTemplateId = nil; selectedTemplateId = ordered[next].id }; return true
    }
}

@MainActor
private final class TemplateGalleryKeyMonitor: ObservableObject {
    private var monitor: Any?
    func install(onMove: @escaping (Int) -> Bool) {
        tearDown()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in guard !(NSApp.keyWindow?.firstResponder is NSTextView) else { return e }; return e.keyCode == 126 ? (onMove(-1) ? nil : e) : (e.keyCode == 125 ? (onMove(1) ? nil : e) : e) }
    }
    func tearDown() { if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil } }
}
