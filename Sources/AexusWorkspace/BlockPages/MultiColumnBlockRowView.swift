import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Shared Block Editing Context Passed Down Recursive Trees & Columns

@MainActor
internal struct BlockTreeEditingCallbacks {
    let pageId: UUID
    let fontDesign: Font.Design
    let isSmallText: Bool
    let uiZoomScale: CGFloat
    let accentColor: Color
    let isReadOnly: Bool
    let allHeadings: [BlockHeadingOutlineItem]
    let repository: BlockPageRepository?
    let workspaceStore: WorkspaceStore?
    let availablePages: [BlockPage]
    let availableNotes: [(id: UUID, title: String)]
    let temporarilyExpandedToggleIds: Set<UUID>
    let highlightedBlockId: UUID?
    let onCloseTemporaryToggle: (UUID) -> Void
    let inlineDatabaseBuilder: ((UUID) -> AnyView)?
    let slashMenuBuilder: (UUID) -> AnyView

    let onMutateBlock: (UUID, (inout PageBlock) -> Void) -> Void
    let onInsertAfter: (UUID, PageBlock) -> Void
    let onInsertInsideToggle: (UUID, PageBlock) -> Void
    let onDeleteBlock: (UUID) -> Void
    let onDuplicateBlock: (UUID) -> Void
    let onMoveBlockDirection: (UUID, BlockMoveDirection) -> Void
    let onTurnIntoColumns: (UUID, Int) -> Void
    let onUnwrapColumns: (UUID) -> Void
    let onAdjustColumnRatio: (UUID, Int, Double) -> Void
    let onAppendBlockToColumn: (UUID, UUID) -> Void
    let onConvertToSyncedBlock: (UUID) -> Void
    let onUnlinkSyncedBlock: (UUID) -> Void
    let onLinkSyncedToPage: (UUID, UUID) -> Void
    let onPropagateSyncedBlocks: (UUID, [PageBlock]) -> Void
    let onOpenSlashMenu: (UUID, String) -> Void
    let onCloseSlashMenu: () -> Void
    let onRequestFocus: (UUID) -> Void
    let onScrollToHeading: (UUID) -> Void

    let onOpenSubpage: ((UUID) -> Void)?
    let onCreateSubpage: ((UUID) -> BlockPage?)?
    let onOpenDatabaseFullScreen: ((UUID) -> Void)?
    let onOpenLinkedNote: ((UUID) -> Void)?
    let onOpenStudyExcerpt: ((UUID, UUID?, Int?) -> Void)?
    let onOpenMindMap: ((UUID) -> Void)?
}

// MARK: - Multi-Column Side-by-Side Layout Container (2 & 3 Columns + Live Ratio Drag Handle)

public struct MultiColumnBlockView: View {
    public let block: PageBlock
    internal let callbacks: BlockTreeEditingCallbacks
    @Binding internal var focusedBlockId: UUID?
    internal let activeSlashAnchorId: UUID?

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovered: Bool = false
    @State private var hoveredDividerIndex: Int? = nil
    @State private var draggingDividerIndex: Int? = nil
    @State private var dragStartColumns: [PageColumn]? = nil
    @State private var measuredWidth: CGFloat = 680
    @State private var didPushResizeCursor: Bool = false

    public var body: some View {
        let _ = l10n.language
        let normalizedColumns = BlockTreeEngine.normalizeColumnRatios(
            block.columns.isEmpty ? [PageColumn(widthRatio: 0.5), PageColumn(widthRatio: 0.5)] : block.columns
        )
        let dividerCount = max(0, normalizedColumns.count - 1)
        let dividerHandleWidth: CGFloat = 14
        let usableWidth = max(180, measuredWidth - CGFloat(dividerCount) * dividerHandleWidth)

        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(normalizedColumns.enumerated()), id: \.element.id) { colIndex, column in
                let colWidth = max(90, usableWidth * CGFloat(column.widthRatio))
                columnPane(column: column, columnIndex: colIndex)
                    .frame(width: colWidth, alignment: .topLeading)

                if colIndex < dividerCount {
                    columnResizeHandle(
                        dividerIndex: colIndex,
                        totalUsableWidth: usableWidth,
                        currentColumns: normalizedColumns
                    )
                    .frame(width: dividerHandleWidth)
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        if geo.size.width > 80 {
                            measuredWidth = geo.size.width
                        }
                    }
                    .onChange(of: geo.size.width) { _, updatedWidth in
                        if updatedWidth > 80 && abs(updatedWidth - measuredWidth) > 0.5 {
                            measuredWidth = updatedWidth
                        }
                    }
            }
        )
        .overlay(alignment: .topTrailing) {
            if isHovered && !callbacks.isReadOnly {
                HStack(spacing: 4) {
                    if normalizedColumns.count < 3 {
                        Button {
                            callbacks.onTurnIntoColumns(block.id, 3)
                        } label: {
                            Label(L10n.t("3 栏", "3 Cols"), systemImage: "plus.rectangle.portrait")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                        .foregroundStyle(.secondary)
                        .aexusPointingHand()
                    } else {
                        Button {
                            callbacks.onTurnIntoColumns(block.id, 2)
                        } label: {
                            Label(L10n.t("2 栏", "2 Cols"), systemImage: "rectangle.split.2x1")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                        .foregroundStyle(.secondary)
                        .aexusPointingHand()
                    }

                    Button {
                        callbacks.onTurnIntoColumns(block.id, normalizedColumns.count)
                    } label: {
                        Text(L10n.t("均分", "Equalize"))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                    .foregroundStyle(.secondary)
                    .aexusPointingHand()
                    .help(L10n.t("重置为等宽分栏", "Reset to Equal Widths"))

                    Button {
                        callbacks.onUnwrapColumns(block.id)
                    } label: {
                        Text(L10n.t("合并单栏", "Unwrap"))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                    }
                    .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                    .foregroundStyle(.secondary)
                    .aexusPointingHand()
                    .help(L10n.t("合并回单栏块列表", "Merge Back to Single Column"))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(BlockEditorTheme.subtleBorder(colorScheme), lineWidth: 0.65)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 4, y: 1)
                .offset(y: -14)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 4)
        .onHover { isHovered = $0 }
        .onDisappear {
            #if canImport(AppKit)
            if didPushResizeCursor {
                NSCursor.pop()
                didPushResizeCursor = false
            }
            #endif
        }
        .animation(.easeOut(duration: 0.14), value: isHovered)
    }

    private func columnPane(column: PageColumn, columnIndex: Int) -> some View {
        var numberedCounter = 0
        let numberedOrdinals: [UUID: Int] = {
            var map: [UUID: Int] = [:]
            for item in column.blocks {
                if item.type == .numberedList {
                    numberedCounter += 1
                    map[item.id] = numberedCounter
                } else {
                    numberedCounter = 0
                }
            }
            return map
        }()

        return VStack(alignment: .leading, spacing: 4) {
            ForEach(column.blocks) { child in
                BlockItemRowView(
                    block: child,
                    numberedIndex: numberedOrdinals[child.id] ?? 1,
                    isInsideColumn: true,
                    callbacks: callbacks,
                    focusedBlockId: $focusedBlockId,
                    activeSlashAnchorId: activeSlashAnchorId
                )
            }

            if !callbacks.isReadOnly {
                Button {
                    callbacks.onAppendBlockToColumn(block.id, column.id)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(L10n.t("在第 \(columnIndex + 1) 栏添加", "Add to Column \(columnIndex + 1)"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.97, cornerRadius: 5, showHoverBackground: true))
                .aexusPointingHand()
                .opacity(isHovered ? 1 : 0.01)
            }
        }
        .padding(.leading, columnIndex == 0 ? 0 : 4)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isHovered ? BlockEditorTheme.subtleBorder(colorScheme) : Color.clear,
                    lineWidth: 0.75
                )
        )
    }

    private func columnResizeHandle(
        dividerIndex: Int,
        totalUsableWidth: CGFloat,
        currentColumns: [PageColumn]
    ) -> some View {
        let isActive = (draggingDividerIndex == dividerIndex) || (hoveredDividerIndex == dividerIndex)

        return ZStack {
            Color.clear
            Capsule()
                .fill(
                    draggingDividerIndex == dividerIndex
                        ? callbacks.accentColor
                        : (isActive ? Color.secondary.opacity(0.42) : BlockEditorTheme.subtleBorder(colorScheme).opacity(isHovered ? 0.8 : 0))
                )
                .frame(width: draggingDividerIndex == dividerIndex ? 3 : 2)
                .padding(.vertical, 6)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredDividerIndex = hovering ? dividerIndex : nil
            #if canImport(AppKit)
            if hovering && !didPushResizeCursor {
                NSCursor.resizeLeftRight.push()
                didPushResizeCursor = true
            } else if !hovering && didPushResizeCursor {
                NSCursor.pop()
                didPushResizeCursor = false
            }
            #endif
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    guard !callbacks.isReadOnly else { return }
                    if dragStartColumns == nil {
                        dragStartColumns = currentColumns
                        draggingDividerIndex = dividerIndex
                    }
                    guard let baseCols = dragStartColumns, totalUsableWidth > 80 else { return }
                    let deltaRatio = Double(value.translation.width / totalUsableWidth)
                    let updated = BlockTreeEngine.adjustColumnRatio(
                        columns: baseCols,
                        dividerIndex: dividerIndex,
                        deltaRatio: deltaRatio
                    )
                    callbacks.onMutateBlock(block.id) { target in
                        target.columns = updated
                    }
                }
                .onEnded { _ in
                    dragStartColumns = nil
                    draggingDividerIndex = nil
                }
        )
    }
}
