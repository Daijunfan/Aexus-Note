import Combine
import Foundation
import AexusCore

/// Ordered page metadata and selection, observed only by page-library consumers.
@MainActor
final class PageLibraryStore: ObservableObject {
    private struct Snapshot {
        var entries: [PageTreeEntry]
        let entryPositions: [PageTreeReference: Int]
        let activeChildPositions: [PageTreeReference: [Int]]
        let deletedCount: Int

        init(entries: [PageTreeEntry]) {
            self.entries = entries
            entryPositions = Dictionary(uniqueKeysWithValues: entries.enumerated().map {
                ($0.element.reference, $0.offset)
            })

            var children: [PageTreeReference: [Int]] = [:]
            var deleted = 0
            for (index, entry) in entries.enumerated() {
                if entry.isDeleted {
                    deleted += 1
                } else if let parent = entry.parent {
                    children[parent, default: []].append(index)
                }
            }
            activeChildPositions = children
            deletedCount = deleted
        }
    }

    @Published private var snapshot = Snapshot(entries: [])
    @Published private(set) var folderId: UUID? = nil

    var entries: [PageTreeEntry] { snapshot.entries }
    var deletedCount: Int { snapshot.deletedCount }

    init() {}

    @discardableResult
    func replaceEntries(_ entries: [PageTreeEntry]) -> Bool {
        guard snapshot.entries != entries else { return false }
        snapshot = Snapshot(entries: entries)
        return true
    }

    func selectFolder(_ id: UUID?) {
        guard folderId != id else { return }
        folderId = id
    }

    /// Includes active and deleted entries; identity is kind plus UUID.
    func entry(for reference: PageTreeReference) -> PageTreeEntry? {
        guard let index = snapshot.entryPositions[reference] else { return nil }
        return snapshot.entries[index]
    }

    /// O(1) bucket lookup followed by O(k) materialization in repository order.
    func activeChildren(of reference: PageTreeReference) -> [PageTreeEntry] {
        snapshot.activeChildPositions[reference, default: []].map { snapshot.entries[$0] }
    }

    /// Metadata cannot change placement, identity, deletion state or index ordering.
    @discardableResult
    func updateMetadata(for reference: PageTreeReference, title: String, icon: String) -> Bool {
        guard let index = snapshot.entryPositions[reference] else { return false }
        let current = snapshot.entries[index]
        guard current.title != title || current.icon != icon else { return false }

        var next = snapshot
        next.entries[index].title = title
        next.entries[index].icon = icon
        snapshot = next
        return true
    }
}
