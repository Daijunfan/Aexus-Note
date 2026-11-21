import Combine
import Foundation
import SwiftUI
import AexusCore

/// Wave-1 compile stub for the workspace state store; replaced with full implementation in Wave 2.
public final class WorkspaceStore: ObservableObject {
    public let repository: WorkspaceRepository
    @Published public var databases: [WorkspaceDatabase] = []
    @Published public var items: [WorkspaceItem] = []

    public init(repository: WorkspaceRepository) {
        self.repository = repository
    }
}

/// Wave-1 compile stub for the full multi-view Workspace Database Studio; replaced in Wave 2.
public struct DatabaseStudioView: View {
    @ObservedObject public var store: WorkspaceStore
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let accentHex: String

    public init(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String
    ) {
        self.store = store
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.accentHex = accentHex
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.split.3x1")
                .font(.title2)
                .foregroundStyle(accentColor)
            Text("Workspace Studio")
                .font(.headline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Wave-1 compile stub for an inline embedded database block inside a Note; replaced in Wave 2.
public struct InlineDatabaseBlockView: View {
    @ObservedObject public var store: WorkspaceStore
    public let databaseId: UUID
    public let preferredViewType: DatabaseViewType?
    public let availableNotes: [(id: UUID, title: String)]
    public let accentColor: Color
    public let onOpenFullStudio: (UUID, DatabaseViewType) -> Void
    public let onDeleteBlock: (() -> Void)?

    public init(
        store: WorkspaceStore,
        databaseId: UUID,
        preferredViewType: DatabaseViewType?,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        onOpenFullStudio: @escaping (UUID, DatabaseViewType) -> Void,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.store = store
        self.databaseId = databaseId
        self.preferredViewType = preferredViewType
        self.availableNotes = availableNotes
        self.accentColor = accentColor
        self.onOpenFullStudio = onOpenFullStudio
        self.onDeleteBlock = onDeleteBlock
    }

    public var body: some View {
        HStack {
            Image(systemName: (preferredViewType ?? .board).iconName)
                .foregroundStyle(accentColor)
            Text("Embedded Database")
                .font(.subheadline.weight(.medium))
            Spacer()
            Button("Open Studio") {
                onOpenFullStudio(databaseId, preferredViewType ?? .board)
            }
            .buttonStyle(.borderless)
            if let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}
