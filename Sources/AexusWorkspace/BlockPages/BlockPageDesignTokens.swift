import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

// MARK: - Block Editor Visual Tokens (Aligned with AppleNotesTheme & Sequoia Light Paper)

@MainActor
public enum BlockEditorTheme {
    public static func pageCanvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#1E1E1F") : Color(wsHex: "#FFFFFF")
    }

    public static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#252528") : Color(wsHex: "#F9F8F5")
    }

    public static func codeSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#18181B") : Color(wsHex: "#F6F5F1")
    }

    public static func subtleBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04)
    }

    public static func syncedRingColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(wsHex: "#FF7A59") : Color(wsHex: "#E8593C")
    }

    public static func blockBackground(for tone: BlockColorTone, scheme: ColorScheme) -> Color {
        guard tone != .default else { return .clear }
        return Color(wsHex: scheme == .dark ? tone.darkBackgroundHex : tone.lightBackgroundHex)
    }

    public static func blockTextForeground(for tone: BlockColorTone, scheme: ColorScheme) -> Color {
        guard tone != .default else { return Color.primary }
        return Color(wsHex: scheme == .dark ? tone.darkInkHex : tone.lightInkHex)
    }

    public static let curatedEmojis: [String] = [
        "📝", "📄", "📚", "📖", "💡", "🚀", "🎯", "⚡️",
        "🧠", "🔬", "🧪", "📐", "🗂️", "📊", "📈", "🗓️",
        "✅", "🔥", "✨", "🌟", "🧭", "🛠️", "💻", "🧩",
        "🎨", "🏛️", "🌿", "☕️", "🔒", "📌", "🏆", "💬"
    ]

    public static let curatedSFSymbols: [String] = [
        "doc.richtext", "doc.text.fill", "book.pages", "books.vertical.fill",
        "sparkles", "lightbulb.fill", "bolt.fill", "flame.fill",
        "hammer.fill", "cpu.fill", "terminal.fill", "chevron.left.forwardslash.chevron.right",
        "tablecells", "rectangle.split.3x1", "calendar", "checklist",
        "arrow.triangle.branch", "brain.head.profile", "graduationcap.fill", "scope",
        "flag.fill", "star.fill", "bookmark.fill", "folder.fill"
    ]

    public static let coverOptions: [(id: String, name: String, previewHex: String)] = [
        ("paper", "Warm Paper", "#E6DAC6"),
        ("ocean", "Nordic Ocean", "#8CC2F2"),
        ("sage", "Botanical Sage", "#9ED1AE"),
        ("dusk", "Royal Dusk", "#B5A8EC"),
        ("sunset", "Amber Sunset", "#F5B88E"),
        ("sand", "Golden Sand", "#ECD08B"),
        ("rose", "Velvet Rose", "#EEA6BD"),
        ("aurora", "Nordic Aurora", "#8EDAD4"),
        ("midnight", "Midnight Ink", "#4C588E"),
        ("graphite", "Carbon Mist", "#B9BEC8")
    ]
}

// MARK: - Adaptive Page Icon View (Emoji or SF Symbol)

public struct BlockPageIconBadge: View {
    public let icon: String
    public var size: CGFloat = 20
    public var accentColor: Color = Color(wsHex: "#E5A900")

    public init(icon: String, size: CGFloat = 20, accentColor: Color = Color(wsHex: "#E5A900")) {
        self.icon = icon
        self.size = size
        self.accentColor = accentColor
    }

    private var trimmedIcon: String {
        icon.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isEmoji: Bool {
        guard !trimmedIcon.isEmpty, !trimmedIcon.hasPrefix("icon:") else { return false }
        if trimmedIcon.contains(".") || trimmedIcon.allSatisfy({ $0.isASCII }) {
            return false
        }
        return true
    }

    private var resolvedSFSymbol: String {
        if trimmedIcon.isEmpty { return "doc.richtext" }
        if trimmedIcon.hasPrefix("icon:") {
            let parts = trimmedIcon.split(separator: ":").map(String.init)
            if parts.count >= 2 {
                switch parts[1].lowercased() {
                case "sun", "cloudsun": return "sun.max.fill"
                case "calendardays", "calendar": return "calendar"
                case "target": return "target"
                case "bookopen", "book": return "book.pages"
                case "clipboardlist", "database": return "tablecells"
                case "leaf", "sprout": return "leaf.fill"
                case "microscope": return "sparkles.rectangle.stack"
                case "graduationcap": return "graduationcap.fill"
                case "compass": return "safari"
                case "scale": return "scalemass.fill"
                case "sparkles", "lightbulb": return "lightbulb.fill"
                default: return "doc.richtext"
                }
            }
            return "doc.richtext"
        }
        return trimmedIcon
    }

    public var body: some View {
        if isEmoji {
            Text(trimmedIcon)
                .font(.system(size: size))
        } else {
            Image(systemName: resolvedSFSymbol)
                .font(.system(size: size * 0.86, weight: .semibold))
                .foregroundStyle(accentColor)
        }
    }
}

// MARK: - Editorial Page Cover Banner View

public struct BlockPageCoverBannerView: View {
    public let coverStyle: String
    public var height: CGFloat = 148
    public var isEditable: Bool = true
    public var onChangeCover: ((String?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false
    @State private var isPickerPresented: Bool = false

    public init(
        coverStyle: String,
        height: CGFloat = 148,
        isEditable: Bool = true,
        onChangeCover: ((String?) -> Void)? = nil
    ) {
        self.coverStyle = coverStyle
        self.height = height
        self.isEditable = isEditable
        self.onChangeCover = onChangeCover
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            coverSurface
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()

            LinearGradient(
                colors: [
                    Color.clear,
                    BlockEditorTheme.pageCanvas(colorScheme).opacity(0.18)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 44)
            .allowsHitTesting(false)

            if isEditable && (isHovered || isPickerPresented) {
                HStack(spacing: 6) {
                    Button {
                        isPickerPresented.toggle()
                    } label: {
                        Label("Change cover", systemImage: "photo.on.rectangle.angled")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $isPickerPresented, arrowEdge: .bottom) {
                        BlockCoverPickerPopover(
                            currentCover: coverStyle,
                            onSelect: { next in
                                onChangeCover?(next)
                                isPickerPresented = false
                            }
                        )
                    }

                    Button {
                        onChangeCover?(nil)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Remove cover")
                }
                .padding(.trailing, 18)
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(BlockEditorTheme.subtleBorder(colorScheme))
                .frame(height: 0.5)
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    @ViewBuilder
    private var coverSurface: some View {
        let trimmed = coverStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        #if canImport(AppKit)
        if trimmed.hasPrefix("file://"),
           let url = URL(string: trimmed),
           let nsImg = NSImage(contentsOf: url) {
            Image(nsImage: nsImg)
                .resizable()
                .scaledToFill()
        } else if trimmed.hasPrefix("/"),
                  let nsImg = NSImage(contentsOfFile: trimmed) {
            Image(nsImage: nsImg)
                .resizable()
                .scaledToFill()
        } else {
            gradientCover(for: trimmed)
        }
        #else
        gradientCover(for: trimmed)
        #endif
    }

    @ViewBuilder
    private func gradientCover(for raw: String) -> some View {
        if raw.hasPrefix("#") {
            let base = Color(wsHex: raw)
            LinearGradient(
                colors: [base.opacity(colorScheme == .dark ? 0.55 : 0.35), base.opacity(colorScheme == .dark ? 0.25 : 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            resolvedGradient(for: raw.lowercased())
        }
    }

    private func resolvedGradient(for key: String) -> LinearGradient {
        let isDark = (colorScheme == .dark)
        let stops: [Color]
        switch key {
        case "ocean", "blue":
            stops = isDark
                ? [Color(wsHex: "#152F4A"), Color(wsHex: "#1C3F60"), Color(wsHex: "#112236")]
                : [Color(wsHex: "#D8ECFF"), Color(wsHex: "#C2E0FC"), Color(wsHex: "#EAF4FF")]
        case "sage", "green":
            stops = isDark
                ? [Color(wsHex: "#1B3326"), Color(wsHex: "#233E2F"), Color(wsHex: "#15261D")]
                : [Color(wsHex: "#DCF0E2"), Color(wsHex: "#C7E4D0"), Color(wsHex: "#EDF7F0")]
        case "dusk", "royal", "purple":
            stops = isDark
                ? [Color(wsHex: "#2B2246"), Color(wsHex: "#21284A"), Color(wsHex: "#352140")]
                : [Color(wsHex: "#E7E0FA"), Color(wsHex: "#D7E3FF"), Color(wsHex: "#F3E0F7")]
        case "sunset", "orange":
            stops = isDark
                ? [Color(wsHex: "#3F2519"), Color(wsHex: "#462E19"), Color(wsHex: "#2E1C24")]
                : [Color(wsHex: "#FFE5D2"), Color(wsHex: "#FFF0D6"), Color(wsHex: "#FFD9DE")]
        case "sand", "amber", "yellow":
            stops = isDark
                ? [Color(wsHex: "#3B3019"), Color(wsHex: "#2D2516"), Color(wsHex: "#3E321C")]
                : [Color(wsHex: "#FBF0D4"), Color(wsHex: "#F4E1B2"), Color(wsHex: "#FDF7E7")]
        case "rose", "pink":
            stops = isDark
                ? [Color(wsHex: "#3E1E2C"), Color(wsHex: "#2F1B29"), Color(wsHex: "#44212B")]
                : [Color(wsHex: "#FFDDE7"), Color(wsHex: "#FCE8F1"), Color(wsHex: "#FFD4DD")]
        case "aurora", "teal":
            stops = isDark
                ? [Color(wsHex: "#143437"), Color(wsHex: "#1B3045"), Color(wsHex: "#19392F")]
                : [Color(wsHex: "#D3F6F2"), Color(wsHex: "#DCF0FF"), Color(wsHex: "#D8F7E6")]
        case "midnight":
            stops = isDark
                ? [Color(wsHex: "#15192C"), Color(wsHex: "#202746"), Color(wsHex: "#111420")]
                : [Color(wsHex: "#DCE1F7"), Color(wsHex: "#E8ECFC"), Color(wsHex: "#CDD6F2")]
        case "graphite", "gray":
            stops = isDark
                ? [Color(wsHex: "#2B2D32"), Color(wsHex: "#212327"), Color(wsHex: "#1B1C20")]
                : [Color(wsHex: "#EAECEF"), Color(wsHex: "#D7DBE2"), Color(wsHex: "#F4F5F7")]
        default: // "paper"
            stops = isDark
                ? [Color(wsHex: "#2E2821"), Color(wsHex: "#211E1B"), Color(wsHex: "#2A241D")]
                : [Color(wsHex: "#F6EFE4"), Color(wsHex: "#EAE0CE"), Color(wsHex: "#FAF6F0")]
        }
        return LinearGradient(colors: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Cover Style & Icon Picker Popovers

public struct BlockCoverPickerPopover: View {
    public let currentCover: String?
    public let onSelect: (String?) -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(currentCover: String?, onSelect: @escaping (String?) -> Void) {
        self.currentCover = currentCover
        self.onSelect = onSelect
    }

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Page Cover")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if currentCover != nil {
                    Button("Remove") {
                        onSelect(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(BlockEditorTheme.coverOptions, id: \.id) { option in
                    let isSelected = currentCover?.lowercased() == option.id
                    Button {
                        onSelect(option.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(wsHex: option.previewHex), Color(wsHex: option.previewHex).opacity(0.55)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(height: 36)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(isSelected ? Color.accentColor : BlockEditorTheme.subtleBorder(colorScheme), lineWidth: isSelected ? 2 : 0.75)
                                )

                            Text(option.name)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            #if canImport(AppKit)
            Divider()
            Button {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                panel.allowsMultipleSelection = false
                panel.canChooseDirectories = false
                if panel.runModal() == .OK, let url = panel.url {
                    onSelect(url.absoluteString)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                    Text("Choose Local Image…")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            #endif
        }
        .padding(14)
        .frame(width: 280)
    }
}

public struct BlockPageIconPickerPopover: View {
    public let currentIcon: String
    public let accentColor: Color
    public let onSelect: (String) -> Void

    @State private var tab: Int = 0
    @State private var filterText: String = ""
    @Environment(\.colorScheme) private var colorScheme

    public init(
        currentIcon: String,
        accentColor: Color = Color(wsHex: "#E5A900"),
        onSelect: @escaping (String) -> Void
    ) {
        self.currentIcon = currentIcon
        self.accentColor = accentColor
        self.onSelect = onSelect
    }

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    private var filteredSymbols: [String] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return BlockEditorTheme.curatedSFSymbols }
        return BlockEditorTheme.curatedSFSymbols.filter { $0.lowercased().contains(q) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Picker("", selection: $tab) {
                    Text("Emoji").tag(0)
                    Text("SF Symbols").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Button {
                    let pool = tab == 0 ? BlockEditorTheme.curatedEmojis : BlockEditorTheme.curatedSFSymbols
                    if let random = pool.randomElement() {
                        onSelect(random)
                    }
                } label: {
                    Image(systemName: "dice")
                        .font(.system(size: 13, weight: .medium))
                        .padding(5)
                        .background(BlockEditorTheme.hoverFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Random icon")
            }

            if tab == 1 {
                TextField("Filter symbols…", text: $filterText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }

            LazyVGrid(columns: gridColumns, spacing: 6) {
                if tab == 0 {
                    ForEach(BlockEditorTheme.curatedEmojis, id: \.self) { emoji in
                        Button {
                            onSelect(emoji)
                        } label: {
                            Text(emoji)
                                .font(.system(size: 18))
                                .frame(width: 28, height: 28)
                                .background(
                                    currentIcon == emoji ? accentColor.opacity(0.20) : BlockEditorTheme.hoverFill(colorScheme).opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ForEach(filteredSymbols, id: \.self) { sym in
                        Button {
                            onSelect(sym)
                        } label: {
                            Image(systemName: sym)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(currentIcon == sym ? accentColor : .primary)
                                .frame(width: 28, height: 28)
                                .background(
                                    currentIcon == sym ? accentColor.opacity(0.20) : BlockEditorTheme.hoverFill(colorScheme).opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 292)
    }
}
