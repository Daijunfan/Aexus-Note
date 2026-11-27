import SwiftUI
import AppKit
import AexusCore

/// Sheet for browsing built-in and custom Note Templates, previewing structure, creating a note
/// from a template, or saving/creating a custom template.
public struct TemplatePickerSheet: View {
    public let templates: [NoteTemplate]
    public let onSelectTemplate: (NoteTemplate) -> Void
    public let onCreateCustomTemplate: (String, String, String) -> Void
    public let onCancel: () -> Void

    @State private var searchQuery: String = ""
    @State private var selectedTemplateId: UUID?
    @State private var isCreatingCustom: Bool = false
    @State private var customName: String = ""
    @State private var customIcon: String = "doc.text.fill"
    @State private var customDescription: String = ""

    private static let goldenAccent = Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)

    private static let iconOptions: [String] = [
        "doc.text.fill", "person.2.fill", "sun.max.fill", "doc.richtext.fill",
        "book.closed.fill", "ladybug.fill", "calendar.badge.checkmark", "checklist",
        "lightbulb.fill", "briefcase.fill", "star.fill", "sparkles"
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
        VStack(spacing: 0) {
            headerBar
            Divider()
            if isCreatingCustom {
                customTemplateForm
            } else {
                templateBrowserBody
            }
            Divider()
            footerBar
        }
        .frame(width: 680, height: 490)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isCreatingCustom ? "Save Custom Template" : "Choose a Template")
                    .font(.title3.weight(.semibold))
                Text(
                    isCreatingCustom
                        ? "Save a reusable custom template for instant note creation."
                        : "Start from a structured Apple Notes layout or save your own template."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if !isCreatingCustom {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField("Search templates…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(width: 190)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Template Browser

    private var templateBrowserBody: some View {
        HStack(spacing: 0) {
            // Left: Template Grid
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let builtIns = filteredTemplates.filter(\.isBuiltIn)
                    let customs = filteredTemplates.filter { !$0.isBuiltIn }

                    if !builtIns.isEmpty {
                        templateSection(title: "Built-In Templates", items: builtIns)
                    }

                    if !customs.isEmpty {
                        templateSection(title: "My Custom Templates", items: customs)
                    }

                    if filteredTemplates.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(.tertiary)
                            Text("No templates match “\(searchQuery)”")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity)

            Divider()

            // Right: Live Template Preview
            previewPane
                .frame(width: 250)
                .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private func templateSection(title: String, items: [NoteTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(items) { template in
                    let isSelected = selectedTemplate?.id == template.id
                    TemplateCardTile(
                        template: template,
                        accentColor: Self.goldenAccent,
                        isSelected: isSelected
                    )
                    .onTapGesture {
                        selectedTemplateId = template.id
                        if NSApp.currentEvent?.clickCount == 2 {
                            onSelectTemplate(template)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var previewPane: some View {
        if let template = selectedTemplate {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Self.goldenAccent.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: template.icon.isEmpty ? "doc.text" : template.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Self.goldenAccent)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(template.isBuiltIn ? "Built-In" : "Custom Template")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !template.description.isEmpty {
                    Text(template.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                Text("Preview")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .textCase(.uppercase)

                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(template.document.segments) { segment in
                            templatePreviewSegment(segment)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("Select a template to preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func templatePreviewSegment(_ segment: DocumentSegment) -> some View {
        switch segment {
        case .richText(_, let paragraphs):
            ForEach(paragraphs) { paragraph in
                let text = paragraph.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    switch paragraph.style {
                    case .title:
                        Text(text)
                            .font(.system(size: 13, weight: .bold))
                            .padding(.bottom, 2)
                    case .heading:
                        Text(text)
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.top, 4)
                    case .subheading:
                        Text(text)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    case .checklist:
                        HStack(spacing: 5) {
                            Image(systemName: paragraph.isChecked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Self.goldenAccent)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    case .bulletList, .dashedList:
                        HStack(alignment: .top, spacing: 5) {
                            Text("•")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.secondary)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    case .numberedList:
                        HStack(alignment: .top, spacing: 5) {
                            Text("1.")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(text)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    case .blockQuote:
                        HStack(spacing: 6) {
                            Capsule()
                                .fill(Self.goldenAccent)
                                .frame(width: 2)
                            Text(text)
                                .font(.system(size: 10.5))
                                .italic()
                                .foregroundStyle(.secondary)
                        }
                    case .monostyled:
                        Text(text)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
                    case .body:
                        Text(text)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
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
                                .lineLimit(1)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(rIdx == 0 && data.hasHeaderRow ? Self.goldenAccent.opacity(0.16) : Color.primary.opacity(0.04))
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.vertical, 3)

        case .divider:
            Divider()
                .padding(.vertical, 3)

        case .sketch:
            Label("Inline Sketch", systemImage: "scribble.variable")
                .font(.caption2)
                .foregroundStyle(.secondary)

        case .audio:
            Label("Audio Block", systemImage: "waveform")
                .font(.caption2)
                .foregroundStyle(.secondary)

        case .attachment:
            Label("Attachment", systemImage: "paperclip")
                .font(.caption2)
                .foregroundStyle(.secondary)

        case .bookmark(_, let url, let title, _):
            Label(title ?? url, systemImage: "link")
                .font(.caption2)
                .foregroundStyle(Self.goldenAccent)
                .lineLimit(1)

        case .database(_, _, let preferredViewType):
            let viewType = preferredViewType ?? .board
            Label("Database (\(viewType.displayName))", systemImage: viewType.iconName)
                .font(.caption2)
                .foregroundStyle(Self.goldenAccent)
                .lineLimit(1)

        case .drawioDiagram(_, _, let caption):
            Label((caption?.isEmpty == false) ? caption! : "Draw.io Diagram", systemImage: "flowchart")
                .font(.caption2)
                .foregroundStyle(Self.goldenAccent)
                .lineLimit(1)

        case .latex(_, let expression):
            Label(expression.isEmpty ? "LaTeX Formula" : expression, systemImage: "function")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: - Create Custom Template Form

    private var customTemplateForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Template Name")
                        .font(.subheadline.weight(.medium))
                    TextField("e.g., Sprint Retrospective", text: $customName)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Icon")
                        .font(.subheadline.weight(.medium))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                        ForEach(Self.iconOptions, id: \.self) { symbol in
                            Button {
                                customIcon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(customIcon == symbol ? Color.black.opacity(0.88) : Self.goldenAccent)
                                    .frame(width: 38, height: 34)
                                    .background(
                                        customIcon == symbol ? Self.goldenAccent : Color(nsColor: .controlBackgroundColor),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Description")
                        .font(.subheadline.weight(.medium))
                    TextField("Short summary of what this template includes", text: $customDescription)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Self.goldenAccent)
                    Text("Your custom template will be saved to your template library for one-click reuse.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(22)
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if isCreatingCustom {
                Button {
                    isCreatingCustom = false
                } label: {
                    Label("Back to Templates", systemImage: "chevron.left")
                }
            } else {
                Button {
                    isCreatingCustom = true
                } label: {
                    Label("Save Current Note as Template…", systemImage: "plus.rectangle.on.folder")
                }
            }

            Spacer()

            Button("Cancel") {
                onCancel()
            }
            .keyboardShortcut(.cancelAction)

            if isCreatingCustom {
                Button("Save Template") {
                    let trimmedName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let trimmedDesc = customDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedName.isEmpty else { return }
                    onCreateCustomTemplate(trimmedName, customIcon, trimmedDesc)
                    customName = ""
                    customDescription = ""
                    isCreatingCustom = false
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Self.goldenAccent)
                .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button("Use Template") {
                    if let selected = selectedTemplate {
                        onSelectTemplate(selected)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Self.goldenAccent)
                .disabled(selectedTemplate == nil)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    // MARK: - Filtering

    private var filteredTemplates: [NoteTemplate] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return templates }
        return templates.filter {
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
}

private struct TemplateCardTile: View {
    let template: NoteTemplate
    let accentColor: Color
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? accentColor : accentColor.opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: template.icon.isEmpty ? "doc.text" : template.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.black.opacity(0.88) : accentColor)
                }

                Text(template.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            Text(template.description.isEmpty ? "Reusable note structure" : template.description)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? accentColor.opacity(0.1) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isSelected ? accentColor : Color(nsColor: .separatorColor).opacity(0.55),
                    lineWidth: isSelected ? 2 : 0.75
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
