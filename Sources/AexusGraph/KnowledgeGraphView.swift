import SwiftUI
import AexusCore

/// Crisp, zero-overhead 120Hz radial mini-graph for `NoteInspectorView` showing the active note
/// and its directly linked neighbors.
public struct KnowledgeGraphView: View {
    public let notes: [Note]
    public let folders: [Folder]
    public let links: [NoteLink]
    public let selectedNoteId: UUID?
    public let isMiniMode: Bool
    public let onSelectNote: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredNoteId: UUID?

    public init(
        notes: [Note],
        folders: [Folder],
        links: [NoteLink],
        selectedNoteId: UUID?,
        isMiniMode: Bool = true,
        onSelectNote: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self.folders = folders
        self.links = links
        self.selectedNoteId = selectedNoteId
        self.isMiniMode = isMiniMode
        self.onSelectNote = onSelectNote
    }

    private struct RadialNode: Identifiable {
        let id: UUID
        let title: String
        let colorHex: String
        let isCenter: Bool
        let position: CGPoint
    }

    public var body: some View {
        GeometryReader { proxy in
            let layout = computeLayout(in: proxy.size)
            ZStack {
                Canvas { context, _ in
                    guard let center = layout.first(where: \.isCenter) else { return }
                    let strokeColor = colorScheme == .dark
                        ? Color.white.opacity(0.22)
                        : Color.black.opacity(0.16)
                    for neighbor in layout where !neighbor.isCenter {
                        var path = Path()
                        path.move(to: center.position)
                        path.addLine(to: neighbor.position)
                        context.stroke(path, with: .color(strokeColor), lineWidth: 1.2)
                    }
                }

                ForEach(layout) { node in
                    let isHovered = hoveredNoteId == node.id
                    let dotSize: CGFloat = node.isCenter ? 14 : (isHovered ? 11 : 9)
                    let dotColor = node.isCenter
                        ? GraphTheme.accentYellow
                        : GraphTheme.swiftUIColor(hex: node.colorHex)

                    VStack(spacing: 3) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: dotSize, height: dotSize)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.25 : 0.85), lineWidth: 1.2)
                            )
                        Text(node.title)
                            .font(.system(size: node.isCenter ? 10 : 9, weight: node.isCenter ? .semibold : .regular))
                            .foregroundStyle(node.isCenter ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 74)
                    }
                    .position(node.position)
                    .contentShape(Rectangle())
                    .onHover { hoveredNoteId = $0 ? node.id : (hoveredNoteId == node.id ? nil : hoveredNoteId) }
                    .onTapGesture {
                        if !node.isCenter { onSelectNote(node.id) }
                    }
                }
            }
        }
    }

    private func computeLayout(in size: CGSize) -> [RadialNode] {
        guard let focusId = selectedNoteId, size.width > 20, size.height > 20 else { return [] }
        let noteMap = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let folderHexMap = Dictionary(uniqueKeysWithValues: folders.map {
            ($0.id, GraphTheme.resolvedFolderColorHex(folderId: $0.id, explicitHex: $0.colorHex))
        })
        guard let centerNote = noteMap[focusId] else { return [] }

        var neighborIds: [UUID] = []
        var seen: Set<UUID> = [focusId]
        for link in links {
            let other: UUID?
            if link.sourceNoteId == focusId { other = link.targetNoteId }
            else if link.targetNoteId == focusId { other = link.sourceNoteId }
            else { other = nil }
            if let other, seen.insert(other).inserted, noteMap[other] != nil {
                neighborIds.append(other)
            }
        }

        let cx = size.width * 0.5
        let cy = size.height * 0.5
        var result: [RadialNode] = [
            RadialNode(
                id: centerNote.id,
                title: centerNote.title.isEmpty ? L10n.t("无标题", "Untitled") : centerNote.title,
                colorHex: folderHexMap[centerNote.folderId] ?? GraphTheme.accentYellowHex,
                isCenter: true,
                position: CGPoint(x: cx, y: cy)
            )
        ]

        let limited = Array(neighborIds.prefix(10))
        let rx = max(32, size.width * 0.34)
        let ry = max(28, size.height * 0.33)
        for (idx, nid) in limited.enumerated() {
            guard let note = noteMap[nid] else { continue }
            let angle = (Double(idx) / Double(max(1, limited.count))) * (.pi * 2) - .pi / 2
            result.append(RadialNode(
                id: note.id,
                title: note.title.isEmpty ? L10n.t("无标题", "Untitled") : note.title,
                colorHex: folderHexMap[note.folderId] ?? GraphTheme.accentYellowHex,
                isCenter: false,
                position: CGPoint(x: cx + CGFloat(cos(angle)) * rx, y: cy + CGFloat(sin(angle)) * ry)
            ))
        }
        return result
    }
}
