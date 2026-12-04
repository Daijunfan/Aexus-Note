import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Sheet Ownership Coordinator (Prevents Duplicate Inline Sheets)

@MainActor
internal final class WorkspaceInlineSheetCoordinator {
    static let shared = WorkspaceInlineSheetCoordinator()

    var studioMountCount: Int = 0
    private var claimedOwnerId: UUID?
    private var claimedItemId: UUID?

    private init() {}

    func claimIfAvailable(ownerId: UUID, itemId: UUID) -> Bool {
        guard studioMountCount == 0 else { return false }
        if claimedOwnerId == nil || claimedOwnerId == ownerId || claimedItemId != itemId {
            claimedOwnerId = ownerId
            claimedItemId = itemId
            return true
        }
        return false
    }

    func release(ownerId: UUID) {
        if claimedOwnerId == ownerId {
            claimedOwnerId = nil
            claimedItemId = nil
        }
    }
}

// MARK: - Global Workspace Overlays Environment & View Modifier

private struct HasWorkspaceGlobalOverlaysKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    var hasWorkspaceGlobalOverlays: Bool {
        get { self[HasWorkspaceGlobalOverlaysKey.self] }
        set { self[HasWorkspaceGlobalOverlaysKey.self] = newValue }
    }
}

private struct WorkspaceGlobalOverlaysModifier: ViewModifier {
    @ObservedObject var store: WorkspaceStore
    let availableNotes: [(id: UUID, title: String)]
    let accentColor: Color
    let accentHex: String
    let toastBottomPadding: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var didRegisterMount: Bool = false

    func body(content: Content) -> some View {
        let resolvedBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        content
            .environment(\.hasWorkspaceGlobalOverlays, true)
            .overlay(alignment: .bottom) {
                if let banner = store.activeUndoBanner {
                    WorkspaceUndoToastOverlay(
                        banner: banner,
                        accentColor: resolvedBlue,
                        onUndo: {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.undoLastAction()
                            }
                        },
                        onDismiss: {
                            withAnimation(WorkspaceDesignTokens.microSpring) {
                                store.dismissUndoBanner()
                            }
                        }
                    )
                    .padding(.bottom, toastBottomPadding)
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(WorkspaceDesignTokens.microSpring, value: store.activeUndoBanner)
            .onAppear {
                if !didRegisterMount {
                    didRegisterMount = true
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount += 1
                }
            }
            .onDisappear {
                if didRegisterMount {
                    didRegisterMount = false
                    WorkspaceInlineSheetCoordinator.shared.studioMountCount = max(
                        0,
                        WorkspaceInlineSheetCoordinator.shared.studioMountCount - 1
                    )
                }
            }
            .sheet(item: $store.inspectedItem) { item in
                ItemDetailSheet(
                    store: store,
                    itemId: item.id,
                    availableNotes: availableNotes,
                    accentColor: resolvedBlue
                )
            }
    }
}

public extension View {
    /// Mounts global Workspace sheets (`ItemDetailSheet`), `WorkspaceUndoToastOverlay`,
    /// and `WorkspaceInlineSheetCoordinator` registration on a root container (`MainWorkspaceView`)
    /// so Studio and inline database blocks share a single conflict-free presentation layer.
    func workspaceGlobalOverlays(
        store: WorkspaceStore,
        availableNotes: [(id: UUID, title: String)],
        accentColor: Color,
        accentHex: String,
        toastBottomPadding: CGFloat = 18
    ) -> some View {
        modifier(
            WorkspaceGlobalOverlaysModifier(
                store: store,
                availableNotes: availableNotes,
                accentColor: accentColor,
                accentHex: accentHex,
                toastBottomPadding: toastBottomPadding
            )
        )
    }
}

// MARK: - Floating Undo / Info Toast Banner

public typealias WorkspaceUndoToastView = WorkspaceUndoToastOverlay

public struct WorkspaceUndoToastOverlay: View {
    public let banner: WorkspaceUndoBanner
    public let accentColor: Color
    public let onUndo: () -> Void
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isUndoHovered = false
    @State private var isCloseHovered = false

    public init(
        banner: WorkspaceUndoBanner,
        accentColor: Color,
        onUndo: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.banner = banner
        self.accentColor = accentColor
        self.onUndo = onUndo
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let _ = l10n.language
        let resolvedBlue = WorkspaceDesignTokens.adaptiveAccentBlue(colorScheme)
        HStack(spacing: 10) {
            Image(systemName: banner.canUndo ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(resolvedBlue)

            Text(banner.message)
                .font(.system(size: WorkspaceDesignTokens.bodySecondary, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if banner.canUndo {
                Button(action: onUndo) {
                    HStack(spacing: 4) {
                        Text(L10n.t("撤销", "Undo"))
                            .font(.system(size: WorkspaceDesignTokens.pillBadge, weight: .semibold))
                        Text("⌘Z")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.4)
                            .opacity(0.8)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: WorkspaceDesignTokens.pillHeight)
                    .foregroundStyle(resolvedBlue)
                    .background(
                        Capsule()
                            .fill(resolvedBlue.opacity(isUndoHovered ? 0.22 : 0.14))
                    )
                }
                .buttonStyle(.plain)
                .onHover { isUndoHovered = $0 }
                .workspacePointingHand()
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isCloseHovered ? .primary : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(isCloseHovered ? WorkspaceDesignTokens.hoverFill(colorScheme) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .onHover { isCloseHovered = $0 }
            .workspacePointingHand()
            .help(L10n.t("关闭", "Dismiss"))
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(WorkspaceDesignTokens.cardBackground(colorScheme))
        )
        .overlay(
            Capsule()
                .stroke(WorkspaceDesignTokens.strongBorder(colorScheme), lineWidth: 0.9)
        )
        .compositingGroup()
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.12),
            radius: 10,
            x: 0,
            y: 4
        )
        .padding(.horizontal, 14)
    }
}
