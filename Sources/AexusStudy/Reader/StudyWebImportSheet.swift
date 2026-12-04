import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AexusCore

// MARK: - Clean Bilingual Web Page & Raw HTML Import Modal Sheet

public struct StudyWebImportSheet: View {
    public let accentColor: Color
    public var onImportURL: (_ urlString: String, _ customTitle: String?) async throws -> Void
    public var onImportRawHTML: (_ html: String, _ title: String, _ sourceURL: String?) async throws -> Void
    public var onImportLocalHTMLFile: ((URL) throws -> Void)?
    public var onClose: () -> Void

    @ObservedObject private var i18n = AexusLocalization.shared

    private enum ImportTab: String, CaseIterable, Identifiable {
        case fromURL
        case pasteHTML

        var id: String { rawValue }
        var title: String {
            switch self {
            case .fromURL: return L10n.t("网址导入", "From URL")
            case .pasteHTML: return L10n.t("粘贴 HTML", "Paste HTML")
            }
        }
        var icon: String {
            switch self {
            case .fromURL: return "globe"
            case .pasteHTML: return "chevron.left.forwardslash.chevron.right"
            }
        }
    }

    @State private var activeTab: ImportTab = .fromURL
    @State private var urlInput: String = ""
    @State private var titleInput: String = ""
    @State private var rawHTMLInput: String = ""
    @State private var baseURLInput: String = ""
    @State private var clipboardURLCandidate: String? = nil
    @State private var isLoading: Bool = false
    @State private var errorMessage: String? = nil
    @FocusState private var isURLFieldFocused: Bool

    public init(
        accentColor: Color = Color(studyHex: StudyDesignTokens.defaultAccentHex),
        onImportURL: @escaping (_ urlString: String, _ customTitle: String?) async throws -> Void,
        onImportRawHTML: @escaping (_ html: String, _ title: String, _ sourceURL: String?) async throws -> Void,
        onImportLocalHTMLFile: ((URL) throws -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.accentColor = accentColor
        self.onImportURL = onImportURL
        self.onImportRawHTML = onImportRawHTML
        self.onImportLocalHTMLFile = onImportLocalHTMLFile
        self.onClose = onClose
    }

    private var canSubmit: Bool {
        guard !isLoading else { return false }
        switch activeTab {
        case .fromURL:
            return StudyWebImporter.normalizedWebURL(from: urlInput) != nil
        case .pasteHTML:
            return !rawHTMLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var body: some View {
        let _ = i18n.isEnglish
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: "globe")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("导入网页到阅读器", "Import Web Page"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.primaryText)
                    Text(L10n.t("离线保存网页正文与排版，支持划词摘录到思维导图", "Save offline for distraction-free reading and mind map excerpts"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                }

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(StudyDesignTokens.secondarySurface, in: Circle())
                }
                .buttonStyle(.plain)
                .studyPointingHand()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            StudyHairlineDivider(axis: .horizontal)

            VStack(alignment: .leading, spacing: 14) {
                // Mode Segmented Control
                HStack(spacing: 3) {
                    ForEach(ImportTab.allCases) { tab in
                        let selected = activeTab == tab
                        Button {
                            withAnimation(StudyDesignTokens.microSpring) {
                                activeTab = tab
                                errorMessage = nil
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(tab.title)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selected ? StudyDesignTokens.cardBackground : Color.clear, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            .foregroundStyle(selected ? StudyDesignTokens.primaryText : StudyDesignTokens.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }
                .padding(3)
                .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))

                if activeTab == .fromURL {
                    urlImportForm
                } else {
                    rawHTMLImportForm
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.orange)
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(StudyDesignTokens.primaryText)
                            .lineLimit(3)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(18)

            Spacer(minLength: 0)

            StudyHairlineDivider(axis: .horizontal)

            // Footer
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                    Text(L10n.t("正在抓取并离线解析网页…", "Fetching and extracting web article…"))
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                } else if onImportLocalHTMLFile != nil {
                    Button(action: pickLocalHTMLFile) {
                        Label(L10n.t("选择本地 HTML 文件…", "Choose Local HTML File…"), systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(StudyDesignTokens.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(AexusTactileButtonStyle(cornerRadius: 7))
                    .studyPointingHand()
                }

                Spacer()

                Button(action: onClose) {
                    Text(L10n.t("取消", "Cancel"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6.5)
                        .background(StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(AexusTactileButtonStyle(cornerRadius: 7.5))
                .keyboardShortcut(.cancelAction)
                .disabled(isLoading)
                .studyPointingHand(!isLoading)

                Button(action: submitImport) {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 12))
                        Text(L10n.t("导入并阅读", "Import & Read"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6.5)
                    .background(canSubmit ? accentColor : StudyDesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .foregroundStyle(canSubmit ? StudyDesignTokens.contrastingForeground(forHex: StudyDesignTokens.defaultAccentHex) : StudyDesignTokens.tertiaryText)
                }
                .buttonStyle(AexusTactileButtonStyle(cornerRadius: 7.5))
                .disabled(!canSubmit)
                .studyPointingHand(canSubmit)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(StudyDesignTokens.sidebarBackground)
        }
        .frame(width: 500, height: activeTab == .fromURL ? 340 : 440)
        .background(StudyDesignTokens.editorBackground)
        .onAppear {
            detectClipboardURL()
            isURLFieldFocused = true
        }
    }

    private var urlImportForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(L10n.t("网页地址 (URL)", "Web Address (URL)"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    Spacer()
                    if let clip = clipboardURLCandidate, urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            urlInput = clip
                        } label: {
                            Label(L10n.t("粘贴剪贴板链接", "Paste Clipboard URL"), systemImage: "doc.on.clipboard")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                        .studyPointingHand()
                    }
                }

                HStack(spacing: 7) {
                    Image(systemName: "link")
                        .font(.system(size: 12))
                        .foregroundStyle(StudyDesignTokens.tertiaryText)
                    mutedPlaceholderField(
                        placeholder: "https://example.com/article",
                        text: $urlInput,
                        fontSize: 13
                    )
                    .focused($isURLFieldFocused)
                    .onSubmit {
                        if canSubmit { submitImport() }
                    }
                    if !urlInput.isEmpty {
                        Button { urlInput = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(StudyDesignTokens.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.8))
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.t("自定义标题（可选，默认自动提取网页标题）", "Custom Title (optional, auto-detected if empty)"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudyDesignTokens.secondaryText)

                mutedPlaceholderField(
                    placeholder: L10n.t("留空将自动识别网页标题", "Leave blank to use page title"),
                    text: $titleInput,
                    fontSize: 13
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.8))
                .onSubmit {
                    if canSubmit { submitImport() }
                }
            }
        }
    }

    private var rawHTMLImportForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("文档标题", "Document Title"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    mutedPlaceholderField(
                        placeholder: L10n.t("未命名网页文档", "Untitled Web Page"),
                        text: $titleInput,
                        fontSize: 12.5
                    )
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6.5)
                    .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("基准链接（可选）", "Base URL (optional)"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    mutedPlaceholderField(
                        placeholder: "https://…",
                        text: $baseURLInput,
                        fontSize: 12.5
                    )
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6.5)
                    .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.t("HTML 源码", "HTML Source"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudyDesignTokens.secondaryText)
                    Spacer()
                    Button {
                        if let paste = NSPasteboard.general.string(forType: .string) {
                            rawHTMLInput = paste
                        }
                    } label: {
                        Label(L10n.t("从剪贴板粘贴", "Paste from Clipboard"), systemImage: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accentColor)
                    }
                    .buttonStyle(.plain)
                    .studyPointingHand()
                }

                TextEditor(text: $rawHTMLInput)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 150)
                    .padding(8)
                    .background(StudyDesignTokens.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudyDesignTokens.subtleBorder, lineWidth: 0.75))
            }
        }
    }

    private func pickLocalHTMLFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.html]
        for ext in ["htm", "xhtml", "webarchive"] {
            if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                types.append(ut)
            }
        }
        panel.allowedContentTypes = types
        panel.prompt = L10n.t("导入 HTML", "Import HTML")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try onImportLocalHTMLFile?(url)
            onClose()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func mutedPlaceholderField(
        placeholder: String,
        text: Binding<String>,
        fontSize: CGFloat
    ) -> some View {
        ZStack(alignment: .leading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(.system(size: fontSize))
                    .foregroundStyle(Color(nsColor: .placeholderTextColor))
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
            TextField("", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: fontSize))
                .foregroundStyle(StudyDesignTokens.primaryText)
                .accessibilityLabel(placeholder)
        }
    }

    private func detectClipboardURL() {
        guard let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              str.lowercased().hasPrefix("http://") || str.lowercased().hasPrefix("https://"),
              StudyWebImporter.normalizedWebURL(from: str) != nil else {
            return
        }
        clipboardURLCandidate = str
    }

    private func submitImport() {
        guard canSubmit else { return }
        errorMessage = nil
        isLoading = true

        Task {
            do {
                switch activeTab {
                case .fromURL:
                    let cleanTitle = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await onImportURL(urlInput, cleanTitle.isEmpty ? nil : cleanTitle)
                case .pasteHTML:
                    let cleanTitle = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanBase = baseURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await onImportRawHTML(
                        rawHTMLInput,
                        cleanTitle.isEmpty ? L10n.t("网页文档", "Web Document") : cleanTitle,
                        cleanBase.isEmpty ? nil : cleanBase
                    )
                }
                isLoading = false
                onClose()
            } catch {
                isLoading = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
