import Foundation
import SwiftUI
import AexusCore

// MARK: - Xmind Canvas View Mode, Visual Styles & Curated Color Themes

/// Primary top-level view mode matching Xmind's Map vs Outliner workflow.
public enum XmindCanvasViewMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case map
    case outline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .map: return "Map"
        case .outline: return "Outliner"
        }
    }

    public var systemImage: String {
        switch self {
        case .map: return "point.3.connected.trianglepath.dotted"
        case .outline: return "list.bullet.indent"
        }
    }
}

/// Visual rendering density for canvas nodes: sleek Xmind topic capsules vs full note preview cards.
public enum XmindNodeVisualStyle: String, CaseIterable, Hashable, Sendable, Identifiable {
    case topic
    case card

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topic: return "Xmind Topic"
        case .card: return "Note Card"
        }
    }

    public var systemImage: String {
        switch self {
        case .topic: return "capsule.portrait"
        case .card: return "rectangle.text.magnifyingglass"
        }
    }
}

/// Branch color assignment strategy across the mind map.
public enum XmindBranchColorMode: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case folder
    case monochrome

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return "Rainbow Branches"
        case .folder: return "Folder Colors"
        case .monochrome: return "Minimal Mono"
        }
    }
}

/// Connector curve rendering override.
public enum XmindLineStyle: String, CaseIterable, Hashable, Sendable, Identifiable {
    case automatic
    case tapered
    case curved
    case orthogonal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "Auto"
        case .tapered: return "Tapered"
        case .curved: return "Curved"
        case .orthogonal: return "Elbow"
        }
    }
}

/// Signature Xmind topic markers (priority, star, flag, idea, urgent, done).
public enum XmindTopicMarker: String, CaseIterable, Hashable, Sendable, Identifiable, Codable {
    case priority1
    case priority2
    case priority3
    case star
    case flag
    case idea
    case fire
    case check

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .priority1: return "Priority 1"
        case .priority2: return "Priority 2"
        case .priority3: return "Priority 3"
        case .star: return "Star"
        case .flag: return "Flag"
        case .idea: return "Idea"
        case .fire: return "Urgent"
        case .check: return "Done"
        }
    }

    public var systemImage: String {
        switch self {
        case .priority1: return "1.circle.fill"
        case .priority2: return "2.circle.fill"
        case .priority3: return "3.circle.fill"
        case .star: return "star.fill"
        case .flag: return "flag.fill"
        case .idea: return "lightbulb.fill"
        case .fire: return "flame.fill"
        case .check: return "checkmark.seal.fill"
        }
    }

    public var colorHex: String {
        switch self {
        case .priority1: return "#FF3B30"
        case .priority2: return "#FF9500"
        case .priority3: return "#007AFF"
        case .star: return "#F59E0B"
        case .flag: return "#EF4444"
        case .idea: return "#EAB308"
        case .fire: return "#F97316"
        case .check: return "#10B981"
        }
    }
}

/// Curated Xmind-grade color themes covering luminous editorial paper palettes and rich dark studio palettes.
public enum XmindColorTheme: String, CaseIterable, Hashable, Sendable, Identifiable {
    case rainbow
    case dawnPaper
    case oceanBreeze
    case botanicalSage
    case sunsetCoral
    case minimalMono
    case midnightAurora
    case obsidianStudio

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rainbow: return "Xmind Rainbow"
        case .dawnPaper: return "Dawn Paper"
        case .oceanBreeze: return "Ocean Breeze"
        case .botanicalSage: return "Botanical Sage"
        case .sunsetCoral: return "Sunset Coral"
        case .minimalMono: return "Minimal Ink"
        case .midnightAurora: return "Midnight Aurora"
        case .obsidianStudio: return "Obsidian Gold"
        }
    }

    public var isDark: Bool {
        switch self {
        case .midnightAurora, .obsidianStudio: return true
        default: return false
        }
    }

    public var canvasBackgroundHex: String {
        switch self {
        case .rainbow: return "#F8FAFC"
        case .dawnPaper: return "#FAF7F2"
        case .oceanBreeze: return "#F3F8FC"
        case .botanicalSage: return "#F4F8F5"
        case .sunsetCoral: return "#FDF7F5"
        case .minimalMono: return "#FAFAFA"
        case .midnightAurora: return "#0D1321"
        case .obsidianStudio: return "#14161A"
        }
    }

    public var toolbarBackgroundHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FCF9F5"
        case .oceanBreeze: return "#F8FBFE"
        case .botanicalSage: return "#F8FBF9"
        case .sunsetCoral: return "#FFFBF9"
        case .minimalMono: return "#FFFFFF"
        case .midnightAurora: return "#121A2C"
        case .obsidianStudio: return "#1B1E24"
        }
    }

    public var cardFillHex: String {
        switch self {
        case .rainbow: return "#FFFFFF"
        case .dawnPaper: return "#FFFDF9"
        case .oceanBreeze: return "#FFFFFF"
        case .botanicalSage: return "#FFFFFF"
        case .sunsetCoral: return "#FFFFFF"
        case .minimalMono: return "#FFFFFF"
        case .midnightAurora: return "#162036"
        case .obsidianStudio: return "#1E222B"
        }
    }

    /// Hero fill color for Central Topic (depth 0) in Xmind Topic mode.
    public var centralTopicHex: String {
        switch self {
        case .rainbow: return "#1E293B"
        case .dawnPaper: return "#2C241E"
        case .oceanBreeze: return "#0F4C81"
        case .botanicalSage: return "#1B4332"
        case .sunsetCoral: return "#9D174D"
        case .minimalMono: return "#18181B"
        case .midnightAurora: return "#4F46E5"
        case .obsidianStudio: return "#D97706"
        }
    }

    /// Secondary gradient stop for Central Topic hero capsule.
    public var centralTopicSecondaryHex: String {
        switch self {
        case .rainbow: return "#334155"
        case .dawnPaper: return "#4A3B31"
        case .oceanBreeze: return "#1D6FA5"
        case .botanicalSage: return "#2D6A4F"
        case .sunsetCoral: return "#BE185D"
        case .minimalMono: return "#27272A"
        case .midnightAurora: return "#7C3AED"
        case .obsidianStudio: return "#F59E0B"
        }
    }

    /// Six curated harmonious branch hues that cycle across main branches and cascade cleanly down subtrees.
    public var branchPaletteHexes: [String] {
        switch self {
        case .rainbow:
            return ["#3B82F6", "#F97316", "#10B981", "#8B5CF6", "#EC4899", "#06B6D4"]
        case .dawnPaper:
            return ["#C85A32", "#D49B27", "#3D7A5A", "#4A6FA5", "#8B5A8C", "#2A8C82"]
        case .oceanBreeze:
            return ["#0284C7", "#0EA5E9", "#0D9488", "#2563EB", "#6366F1", "#06B6D4"]
        case .botanicalSage:
            return ["#2D6A4F", "#40916C", "#74A57F", "#D4A017", "#3A86A8", "#52B788"]
        case .sunsetCoral:
            return ["#E11D48", "#F97316", "#EC4899", "#D97706", "#9333EA", "#F43F5E"]
        case .minimalMono:
            return ["#27272A", "#3F3F46", "#52525B", "#18181B", "#4B5563", "#334155"]
        case .midnightAurora:
            return ["#38BDF8", "#34D399", "#A78BFA", "#FB7185", "#FBBF24", "#22D3EE"]
        case .obsidianStudio:
            return ["#F59E0B", "#60A5FA", "#34D399", "#C084FC", "#F472B6", "#2DD4BF"]
        }
    }

    public func branchColorHex(at index: Int) -> String {
        let palette = branchPaletteHexes
        guard !palette.isEmpty else { return GraphTheme.accentYellowHex }
        let safeIdx = ((index % palette.count) + palette.count) % palette.count
        return palette[safeIdx]
    }

    /// Standard custom swatch choices offered in card right-click `Topic Color ▸`.
    public static let customColorSwatches: [(name: String, hex: String)] = [
        ("Azure", "#3B82F6"),
        ("Coral", "#F97316"),
        ("Emerald", "#10B981"),
        ("Violet", "#8B5CF6"),
        ("Rose", "#EC4899"),
        ("Teal", "#06B6D4"),
        ("Amber", "#E5A900"),
        ("Slate", "#475569")
    ]
}

// MARK: - Per-Node Xmind Customization Persistence (Colors & Markers)

/// Persists optional per-node custom topic colors and Xmind markers cleanly in UserDefaults
/// without altering the SQLite note schema.
@MainActor
public final class XmindNodeStyleStore: ObservableObject {
    @Published public private(set) var customColorByNodeId: [UUID: String] = [:]
    @Published public private(set) var markerByNodeId: [UUID: XmindTopicMarker] = [:]

    private let colorKey: String
    private let markerKey: String
    private let defaults: UserDefaults

    public init(
        defaults: UserDefaults = .standard,
        colorKey: String = "aexus.xmind.nodeCustomColors",
        markerKey: String = "aexus.xmind.nodeMarkers"
    ) {
        self.defaults = defaults
        self.colorKey = colorKey
        self.markerKey = markerKey
        load()
    }

    public func setCustomColor(_ hex: String?, for nodeId: UUID) {
        if let hex, !hex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            customColorByNodeId[nodeId] = hex
        } else {
            customColorByNodeId.removeValue(forKey: nodeId)
        }
        saveColors()
    }

    public func setMarker(_ marker: XmindTopicMarker?, for nodeId: UUID) {
        if let marker {
            markerByNodeId[nodeId] = marker
        } else {
            markerByNodeId.removeValue(forKey: nodeId)
        }
        saveMarkers()
    }

    public func resolvedAccentHex(
        for node: GraphNode,
        theme: XmindColorTheme,
        branchColorMode: XmindBranchColorMode
    ) -> String {
        if let custom = customColorByNodeId[node.id] {
            return custom
        }
        switch branchColorMode {
        case .rainbow:
            if node.layerIndex == 0 && node.outDegree > 0 {
                return theme.centralTopicHex
            }
            return theme.branchColorHex(at: node.branchColorIndex)
        case .folder:
            return node.folderColorHex
        case .monochrome:
            return theme.isDark ? "#94A3B8" : "#334155"
        }
    }

    private func load() {
        if let data = defaults.data(forKey: colorKey),
           let raw = try? JSONDecoder().decode([String: String].self, from: data) {
            var map: [UUID: String] = [:]
            for (k, v) in raw {
                if let id = UUID(uuidString: k) { map[id] = v }
            }
            customColorByNodeId = map
        }
        if let data = defaults.data(forKey: markerKey),
           let raw = try? JSONDecoder().decode([String: XmindTopicMarker].self, from: data) {
            var map: [UUID: XmindTopicMarker] = [:]
            for (k, v) in raw {
                if let id = UUID(uuidString: k) { map[id] = v }
            }
            markerByNodeId = map
        }
    }

    private func saveColors() {
        let raw = Dictionary(uniqueKeysWithValues: customColorByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: colorKey)
        }
    }

    private func saveMarkers() {
        let raw = Dictionary(uniqueKeysWithValues: markerByNodeId.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: markerKey)
        }
    }
}
