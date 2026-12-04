import Foundation
import SwiftUI
import AexusCore
#if canImport(AppKit)
import AppKit
#endif

/// Responsive Notion-style Gallery card grid over a `WorkspaceDatabase`.
public struct DatabaseGalleryView: View {
    @ObservedObject public var store: WorkspaceStore
    public let database: WorkspaceDatabase
    public let compact: Bool
    public let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared

    @State private var isAddingCard = false
    @State private var newCardTitle = ""
    @State private var newCardFocusToken: Int = 0
    @State private var isNewCardInputFocused: Bool = false
    @State private var isHoveringNewCardSlot: Bool = false

    public init(
        store: WorkspaceStore,
        database: WorkspaceDatabase,
        compact: Bool = false,
        accentColor: Color
    ) {
        self.store = store
        self.database = database
        self.compact = compact
        self.accentColor = accentColor
    }

    private var liveDatabase: WorkspaceDatabase {
        store.databases.first(where: { $0.id == database.id }) ?? database
    }

    private var items: [WorkspaceItem] {
        store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact)
    }

    private var cardProperties: [DatabasePropertySchema] {
        liveDatabase.properties.filter(\.isVisibleInCard)
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: compact ? 210 : 250, maximum: 360), spacing: compact ? 10 : 14)]
    }

    public var body: some View {
        let _ = l10n.language
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                if !compact {
                    galleryHeaderBar
                }

                LazyVGrid(columns: gridColumns, spacing: compact ? 10 : 14) {
                    ForEach(items) { item in
                        GalleryItemCard(
                            store: store,
                            database: liveDatabase,
                            item: item,
                            cardProperties: cardProperties,
                            compact: compact,
                            accentColor: accentColor
                        )
                    }

                    newCardSlot
                }
            }
            .padding(compact ? 12 : 18)
        }
        .background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    // MARK: - Header Bar

    private var galleryHeaderBar: some View {
        HStack {
            Text(L10n.t("\(items.count) 张卡片", "\(items.count) \(items.count == 1 ? "card" : "cards")"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                isAddingCard = true
                newCardFocusToken &+= 1
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text(L10n.t("新建卡片", "New Card"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .workspacePointingHand()
        }
    }

    // MARK: - + New Card Slot

    private var newCardSlot: some View {
        Group {
            if isAddingCard {
                let canAdd = !newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("新建卡片", "New Card"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 0) {
                        #if canImport(AppKit)
                        WorkspaceCommitTextField(
                            text: $newCardTitle,
                            placeholder: L10n.t("卡片标题…", "Card title…"),
                            font: .systemFont(ofSize: 13, weight: .regular),
                            focusToken: newCardFocusToken,
                            onFocusChange: { isNewCardInputFocused = $0 },
                            onCancel: {
                                newCardTitle = ""
                                isAddingCard = false
                                isNewCardInputFocused = false
                            },
                            onSubmit: { createCard() }
                        )
                        .frame(height: 19)
                        #else
                        TextField(L10n.t("卡片标题…", "Card title…"), text: $newCardTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onSubmit { createCard() }
                        #endif
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isNewCardInputFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.9)
                    )

                    HStack {
                        Button(L10n.t("取消", "Cancel")) {
                            newCardTitle = ""
                            isAddingCard = false
                            isNewCardInputFocused = false
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                        .workspacePointingHand()

                        Spacer()

                        Button {
                            createCard()
                        } label: {
                            Text(L10n.t("添加卡片", "Add Card"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(canAdd ? Color.white : .secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background(
                                    canAdd ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAdd)
                        .workspacePointingHand(canAdd)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: compact ? 136 : 168, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(NotionSurfaceStyle.cardBackground(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(accentColor.opacity(0.45), lineWidth: 1.2)
                )
            } else {
                Button {
                    isAddingCard = true
                    newCardFocusToken &+= 1
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(accentColor)
                        Text(L10n.t("新建卡片", "New Card"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(isHoveringNewCardSlot ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: compact ? 136 : 168)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(NotionSurfaceStyle.panelBackground(colorScheme).opacity(isHoveringNewCardSlot ? 0.85 : 0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isHoveringNewCardSlot ? accentColor.opacity(0.45) : NotionSurfaceStyle.strongBorder(colorScheme),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .workspacePointingHand()
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isHoveringNewCardSlot = hovering
                    }
                }
            }
        }
    }

    private func createCard() {
        let trimmed = newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.createItem(inDatabase: liveDatabase.id, title: trimmed)
        newCardTitle = ""
        isAddingCard = false
    }
}

// MARK: - Gallery Card

private struct GalleryItemCard: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase
    let item: WorkspaceItem
    let cardProperties: [DatabasePropertySchema]
    let compact: Bool
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var isHovering = false

    private var column: KanbanColumn? {
        database.columns.first(where: { $0.id == item.columnId })
    }

    private var coverBaseColor: Color {
        if let hex = item.coverColorHex, !hex.isEmpty {
            return Color(wsHex: hex)
        }
        if let col = column {
            return Color(wsHex: col.colorHex)
        }
        return accentColor
    }

    var body: some View {
        let _ = l10n.language
        VStack(alignment: .leading, spacing: 0) {
            coverBanner

            VStack(alignment: .leading, spacing: 8) {
                // Checkbox + Title
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        store.toggleItemCompleted(id: item.id)
                    } label: {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15))
                            .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : .secondary)
                            .padding(.top, 1)
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()

                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 0)
                }

                // Notes Snippet Preview
                let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedNotes.isEmpty {
                    Text(trimmedNotes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                // Status Stage Pill + Priority
                HStack(spacing: 6) {
                    if let col = column {
                        let stageColor = Color(wsHex: col.colorHex)
                        HStack(spacing: 4) {
                            Circle()
                                .fill(stageColor)
                                .frame(width: 6, height: 6)
                            Text(col.localizedDisplayName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(stageColor)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(stageColor.opacity(0.13), in: Capsule())
                    }

                    if item.priority != .none {
                        Text("\(item.priority.badgeText) \(item.priority.localizedDisplayName)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(item.priority.swiftUIColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(item.priority.swiftUIColor.opacity(0.12), in: Capsule())
                    }
                }

                // Card-Visible Custom Property Chips
                if !cardProperties.isEmpty {
                    propertyChipsSection
                }

                // Subtask Progress Bar
                if !item.subtasks.isEmpty {
                    subtaskProgressBar
                }

                Spacer(minLength: 2)

                // Footer Metadata (Due Date + Linked Note)
                footerStrip
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 150 : 185, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(NotionSurfaceStyle.cardBackground(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    isHovering ? accentColor.opacity(0.45) : NotionSurfaceStyle.border(colorScheme),
                    lineWidth: 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.26 : (isHovering ? 0.09 : 0.04)),
            radius: isHovering ? 8 : 3,
            x: 0,
            y: isHovering ? 3 : 1
        )
        .offset(y: isHovering ? -1.5 : 0)
        .scaleEffect(isHovering ? 1.01 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
        .workspacePointingHand()
        .onTapGesture {
            store.openItemDetail(item)
        }
        .onHover { hovering in
            withAnimation(AexusMotion.microHover) {
                isHovering = hovering
            }
        }
        .contextMenu {
            Button(L10n.t("打开详情", "Open Details")) { store.openItemDetail(item) }
            Button(item.isCompleted ? L10n.t("标记为未完成", "Mark Incomplete") : L10n.t("标记为已完成", "Mark Completed")) {
                store.toggleItemCompleted(id: item.id)
            }
            Button(item.isFlagged ? L10n.t("取消标旗", "Remove Flag") : L10n.t("标旗项目", "Flag Item")) {
                var updated = item
                updated.isFlagged.toggle()
                store.saveItem(updated)
            }
            Menu(L10n.t("移动至阶段", "Move to Stage")) {
                ForEach(database.sortedColumns) { col in
                    Button(col.localizedDisplayName) {
                        store.moveItemToColumn(itemId: item.id, columnId: col.id)
                    }
                }
            }
            if let noteId = item.linkedNoteId {
                Button(L10n.t("打开关联笔记", "Open Linked Note")) {
                    store.onOpenLinkedNote?(noteId)
                }
            }
            Divider()
            Button(L10n.t("删除卡片", "Delete Card"), role: .destructive) {
                store.deleteItem(id: item.id)
            }
        }
    }

    // MARK: - Cover Banner

    private var coverBanner: some View {
        let hasExplicitCover = !(item.coverColorHex ?? "").isEmpty
        return ZStack(alignment: .topTrailing) {
            LinearGradient(
                colors: [
                    coverBaseColor.opacity(hasExplicitCover ? 0.34 : 0.18),
                    coverBaseColor.opacity(hasExplicitCover ? 0.14 : 0.06)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: compact ? 26 : 36)

            if item.isFlagged {
                HStack(spacing: 3) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 9))
                    Text(L10n.t("已标旗", "Flagged"))
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(wsHex: "#FF9500"), in: Capsule())
                .padding(6)
            }
        }
    }

    // MARK: - Custom Property Chips

    private struct PopulatedCardProperty: Identifiable {
        let schema: DatabasePropertySchema
        let value: PropertyValue
        var id: UUID { schema.id }
    }

    @ViewBuilder
    private var propertyChipsSection: some View {
        let populated = cardProperties.compactMap { schema -> PopulatedCardProperty? in
            guard let val = item.propertyValues[schema.id] else { return nil }
            let display = val.localizedDisplayText(schema: schema).trimmingCharacters(in: .whitespacesAndNewlines)
            if display.isEmpty { return nil }
            return PopulatedCardProperty(schema: schema, value: val)
        }

        if !populated.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(populated) { entry in
                        propertyChip(schema: entry.schema, value: entry.value)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func propertyChip(schema: DatabasePropertySchema, value: PropertyValue) -> some View {
        switch value {
        case .select(let optId):
            if let opt = schema.options.first(where: { $0.id == optId }) {
                Text(opt.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(wsHex: opt.colorHex))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
            }
        case .multiSelect(let optIds):
            ForEach(schema.options.filter { optIds.contains($0.id) }) { opt in
                Text(opt.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(wsHex: opt.colorHex))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(wsHex: opt.colorHex).opacity(0.14), in: Capsule())
            }
        case .checkbox(let flag):
            HStack(spacing: 3) {
                Image(systemName: flag ? "checkmark.square.fill" : "square")
                    .font(.system(size: 9))
                Text(schema.name)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(flag ? accentColor : .secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
        case .date(let d):
            if let d {
                Text(L10n.t("\(schema.name)：\(NotionSurfaceStyle.shortDateText(d))", "\(schema.name): \(NotionSurfaceStyle.shortDateText(d))"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
            }
        case .number(let num):
            Text(L10n.t("\(schema.name)：\(NotionSurfaceStyle.formatNumber(num))", "\(schema.name): \(NotionSurfaceStyle.formatNumber(num))"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
        default:
            Text(L10n.t("\(schema.name)：\(value.localizedDisplayText(schema: schema))", "\(schema.name): \(value.localizedDisplayText(schema: schema))"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
        }
    }

    // MARK: - Subtask Progress Bar

    private var subtaskProgressBar: some View {
        let completed = item.completedSubtaskCount
        let total = item.subtasks.count
        let fraction = total > 0 ? Double(completed) / Double(total) : 0

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: "checklist")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Text(L10n.t("\(completed)/\(total) 项子任务", "\(completed)/\(total) subtasks"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(NotionSurfaceStyle.subtleFill(colorScheme))
                    Capsule()
                        .fill(completed == total ? Color(wsHex: "#34C759") : accentColor)
                        .frame(width: max(0, geo.size.width * fraction))
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: - Footer Strip

    @ViewBuilder
    private var footerStrip: some View {
        if item.dueDate != nil || item.linkedNoteId != nil || !item.tags.isEmpty {
            HStack(spacing: 6) {
                if let dueDate = item.dueDate {
                    let overdue = item.isOverdue()
                    HStack(spacing: 3) {
                        Image(systemName: overdue ? "exclamationmark.circle.fill" : "calendar")
                            .font(.system(size: 9.5))
                        Text(NotionSurfaceStyle.shortDateText(dueDate, includeTime: item.hasTime))
                            .font(.system(size: 10.5, weight: overdue ? .semibold : .medium))
                    }
                    .foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(
                            overdue
                                ? NotionSurfaceStyle.overdueColor.opacity(0.11)
                                : NotionSurfaceStyle.subtleFill(colorScheme)
                        )
                    )
                }

                if let noteId = item.linkedNoteId {
                    Button {
                        store.onOpenLinkedNote?(noteId)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 9.5))
                            Text(L10n.t("笔记", "Note"))
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .workspacePointingHand()
                }

                Spacer(minLength: 0)

                if let firstTag = item.tags.first {
                    Text("#\(firstTag)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
