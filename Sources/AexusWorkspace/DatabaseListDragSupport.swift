import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif
import AexusCore

// MARK: - Manual Drag-to-Reorder Support

internal struct OptionalListRowDragModifier: ViewModifier {
    let enabled: Bool
    let isGroupingByStage: Bool
    let itemId: UUID
    let targetItem: WorkspaceItem
    let databaseId: UUID?
    let store: WorkspaceStore
    @Binding var draggingItemId: UUID?
    @Binding var dropTargetItemId: UUID?

    func body(content: Content) -> some View {
        if enabled, let databaseId {
            content
                .onDrag {
                    draggingItemId = itemId
                    return NSItemProvider(object: itemId.uuidString as NSString)
                }
                .onDrop(
                    of: [.plainText],
                    delegate: DatabaseListRowDropDelegate(
                        targetItem: targetItem,
                        databaseId: databaseId,
                        isGroupingByStage: isGroupingByStage,
                        store: store,
                        draggingItemId: $draggingItemId,
                        dropTargetItemId: $dropTargetItemId
                    )
                )
        } else {
            content
        }
    }
}

private struct DatabaseListRowDropDelegate: DropDelegate {
    let targetItem: WorkspaceItem
    let databaseId: UUID
    let isGroupingByStage: Bool
    let store: WorkspaceStore
    @Binding var draggingItemId: UUID?
    @Binding var dropTargetItemId: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if dropTargetItemId != targetItem.id {
            withAnimation(WorkspaceDesignTokens.microSpring) {
                dropTargetItemId = targetItem.id
            }
        }
    }

    func dropExited(info: DropInfo) {
        if dropTargetItemId == targetItem.id {
            withAnimation(WorkspaceDesignTokens.microSpring) {
                dropTargetItemId = nil
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        if dropTargetItemId == targetItem.id {
            dropTargetItemId = nil
        }
        let fallbackId = draggingItemId
        draggingItemId = nil

        let targetStore = store
        let targetDbId = databaseId
        let destinationItem = targetItem
        let groupedByStage = isGroupingByStage

        guard let provider = info.itemProviders(for: [.plainText]).first else {
            if let fallbackId {
                Task { @MainActor in
                    Self.applyReorder(
                        droppedId: fallbackId,
                        beforeItem: destinationItem,
                        databaseId: targetDbId,
                        isGroupingByStage: groupedByStage,
                        store: targetStore
                    )
                }
                return true
            }
            return false
        }

        provider.loadObject(ofClass: NSString.self) { object, _ in
            let parsedId: UUID?
            if let raw = object as? NSString {
                parsedId = UUID(uuidString: (raw as String).trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                parsedId = nil
            }
            guard let resolvedId = parsedId ?? fallbackId else { return }
            Task { @MainActor in
                Self.applyReorder(
                    droppedId: resolvedId,
                    beforeItem: destinationItem,
                    databaseId: targetDbId,
                    isGroupingByStage: groupedByStage,
                    store: targetStore
                )
            }
        }
        return true
    }

    @MainActor
    private static func applyReorder(
        droppedId: UUID,
        beforeItem: WorkspaceItem,
        databaseId: UUID,
        isGroupingByStage: Bool,
        store: WorkspaceStore
    ) {
        guard droppedId != beforeItem.id,
              store.allItems.contains(where: { $0.id == droppedId && $0.databaseId == databaseId }) else {
            return
        }

        if isGroupingByStage {
            let targetColumnId = beforeItem.columnId
            let visibleColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: true)
                .filter { $0.columnId == targetColumnId && !$0.isCompleted }
                .map(\.id)
            let allColumnIds = store.items(forDatabase: databaseId, applyCurrentFilters: false)
                .filter { $0.columnId == targetColumnId && !$0.isCompleted }
                .map(\.id)

            // Record positions BEFORE removing `droppedId` so downward same-column drags insert AFTER `beforeItem`.
            let sourceIdx = visibleColumnIds.firstIndex(of: droppedId)
            let destIdx = visibleColumnIds.firstIndex(of: beforeItem.id)
            let isMovingDownwardInSameColumn: Bool = {
                guard let sourceIdx, let destIdx else { return false }
                return sourceIdx < destIdx
            }()

            var orderedIds = visibleColumnIds.filter { $0 != droppedId }
            if let targetIdx = orderedIds.firstIndex(of: beforeItem.id) {
                let insertionIdx = isMovingDownwardInSameColumn
                    ? min(targetIdx + 1, orderedIds.count)
                    : targetIdx
                orderedIds.insert(droppedId, at: insertionIdx)
            } else {
                orderedIds.append(droppedId)
            }
            for id in allColumnIds where id != droppedId && !orderedIds.contains(id) {
                orderedIds.append(id)
            }

            withAnimation(WorkspaceDesignTokens.microSpring) {
                store.reorderItems(
                    databaseId: databaseId,
                    columnId: targetColumnId,
                    orderedItemIds: orderedIds
                )
            }
        } else {
            let visibleFlatIds = store.items(forDatabase: databaseId, applyCurrentFilters: true)
                .filter { !$0.isCompleted }
                .map(\.id)
            let allFlatIds = store.items(forDatabase: databaseId, applyCurrentFilters: false)
                .filter { !$0.isCompleted }
                .map(\.id)

            let sourceIdx = visibleFlatIds.firstIndex(of: droppedId) ?? allFlatIds.firstIndex(of: droppedId)
            let destIdx = visibleFlatIds.firstIndex(of: beforeItem.id) ?? allFlatIds.firstIndex(of: beforeItem.id)
            let isMovingDownward: Bool = {
                guard let sourceIdx, let destIdx else { return false }
                return sourceIdx < destIdx
            }()

            var orderedIds = visibleFlatIds.filter { $0 != droppedId }
            if let targetIdx = orderedIds.firstIndex(of: beforeItem.id) {
                let insertionIdx = isMovingDownward
                    ? min(targetIdx + 1, orderedIds.count)
                    : targetIdx
                orderedIds.insert(droppedId, at: insertionIdx)
            } else {
                orderedIds.append(droppedId)
            }
            for id in allFlatIds where id != droppedId && !orderedIds.contains(id) {
                orderedIds.append(id)
            }

            withAnimation(WorkspaceDesignTokens.microSpring) {
                store.reorderDatabaseItems(
                    databaseId: databaseId,
                    orderedItemIds: orderedIds
                )
            }
        }
    }
}
