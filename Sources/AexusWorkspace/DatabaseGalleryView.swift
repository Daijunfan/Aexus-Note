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
    @State private var isAddingCard = false
    @State private var newCardTitle = ""
    @State private var newCardFocusToken = 0
    @State private var isNewCardInputFocused = false
    @State private var isHoveringNewCardSlot = false

    public init(store: WorkspaceStore, database: WorkspaceDatabase, compact: Bool = false, accentColor: Color) {
        self.store = store; self.database = database; self.compact = compact; self.accentColor = accentColor
    }

    private var liveDatabase: WorkspaceDatabase { store.databases.first(where: { $0.id == database.id }) ?? database }
    private var items: [WorkspaceItem] { store.items(forDatabase: liveDatabase.id, applyCurrentFilters: !compact) }
    private var cardProperties: [DatabasePropertySchema] { liveDatabase.properties.filter(\.isVisibleInCard) }

    public var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                if !compact {
                    HStack {
                        Text(L10n.t("\(items.count) 张卡片", "\(items.count) \(items.count == 1 ? "card" : "cards")")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Button { isAddingCard = true; newCardFocusToken &+= 1 } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                                Text(L10n.t("新建卡片", "New Card")).font(.system(size: 12, weight: .semibold))
                            }.foregroundStyle(accentColor).padding(.horizontal, 10).padding(.vertical, 5)
                                .background(accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }.buttonStyle(.plain).workspacePointingHand()
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 210 : 250, maximum: 360), spacing: compact ? 10 : 14)], spacing: compact ? 10 : 14) {
                    ForEach(items) { GalleryItemCard(store: store, database: liveDatabase, item: $0, cardProperties: cardProperties, compact: compact, accentColor: accentColor) }
                    newCardSlot
                }
            }.padding(compact ? 12 : 18)
        }.background(NotionSurfaceStyle.canvasBackground(colorScheme))
    }

    @ViewBuilder
    private var newCardSlot: some View {
        if isAddingCard {
            let canAdd = !newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let reset = { newCardTitle = ""; isAddingCard = false; isNewCardInputFocused = false }
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("新建卡片", "New Card")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    #if canImport(AppKit)
                    WorkspaceCommitTextField(text: $newCardTitle, placeholder: L10n.t("卡片标题…", "Card title…"), font: .systemFont(ofSize: 13, weight: .regular),
                                             focusToken: newCardFocusToken, onFocusChange: { isNewCardInputFocused = $0 }, onCancel: reset, onSubmit: createCard).frame(height: 19)
                    #else
                    TextField(L10n.t("卡片标题…", "Card title…"), text: $newCardTitle).textFieldStyle(.plain).font(.system(size: 13)).onSubmit(createCard)
                    #endif
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(isNewCardInputFocused ? accentColor : NotionSurfaceStyle.border(colorScheme), lineWidth: 0.9))
                HStack {
                    Button(L10n.t("取消", "Cancel"), action: reset).buttonStyle(.plain).foregroundStyle(.secondary).font(.caption).workspacePointingHand()
                    Spacer()
                    Button(action: createCard) {
                        Text(L10n.t("添加卡片", "Add Card")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(canAdd ? Color.white : .secondary)
                            .padding(.horizontal, 11).padding(.vertical, 4.5)
                            .background(canAdd ? accentColor : NotionSurfaceStyle.subtleFill(colorScheme), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }.buttonStyle(.plain).disabled(!canAdd).workspacePointingHand(canAdd)
                }
                Spacer(minLength: 0)
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: compact ? 150 : 185, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(NotionSurfaceStyle.cardBackground(colorScheme)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accentColor.opacity(0.45), lineWidth: 1.2))
        } else {
            Button { isAddingCard = true; newCardFocusToken &+= 1 } label: {
                VStack(spacing: 8) {
                    Image(systemName: "plus.circle").font(.system(size: 22, weight: .light)).foregroundStyle(accentColor)
                    Text(L10n.t("新建卡片", "New Card")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(isHoveringNewCardSlot ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity, minHeight: compact ? 150 : 185)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(NotionSurfaceStyle.panelBackground(colorScheme).opacity(isHoveringNewCardSlot ? 0.85 : 0.55)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isHoveringNewCardSlot ? accentColor.opacity(0.45) : NotionSurfaceStyle.strongBorder(colorScheme), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).workspacePointingHand().onHover { h in withAnimation(.easeOut(duration: 0.14)) { isHoveringNewCardSlot = h } }
        }
    }

    private func createCard() {
        let t = newCardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        _ = store.createItem(inDatabase: liveDatabase.id, title: t)
        newCardTitle = ""; isAddingCard = false
    }
}

private struct GalleryItemCard: View {
    @ObservedObject var store: WorkspaceStore
    let database: WorkspaceDatabase, item: WorkspaceItem, cardProperties: [DatabasePropertySchema], compact: Bool, accentColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    private var column: KanbanColumn? { database.columns.first(where: { $0.id == item.columnId }) }
    private var coverBaseColor: Color {
        if let hex = item.coverColorHex, !hex.isEmpty { return Color(wsHex: hex) }
        return column.map { Color(wsHex: $0.colorHex) } ?? accentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverBanner
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Button { store.toggleItemCompleted(id: item.id) } label: {
                        Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 15))
                            .foregroundStyle(item.isCompleted ? Color(wsHex: "#34C759") : .secondary).padding(.top, 1)
                    }.buttonStyle(.plain).workspacePointingHand()
                    Text(item.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(item.isCompleted ? .secondary : .primary)
                        .strikethrough(item.isCompleted).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                let trimmedNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedNotes.isEmpty { Text(trimmedNotes).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading) }
                HStack(spacing: 6) {
                    if let col = column {
                        let c = Color(wsHex: col.colorHex)
                        HStack(spacing: 4) { Circle().fill(c).frame(width: 6, height: 6); Text(col.localizedDisplayName).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(c).lineLimit(1) }
                            .padding(.horizontal, 7).padding(.vertical, 2.5).background(c.opacity(0.13), in: Capsule())
                    }
                    if item.priority != .none {
                        Text("\(item.priority.badgeText) \(item.priority.localizedDisplayName)").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(item.priority.swiftUIColor).padding(.horizontal, 6).padding(.vertical, 2.5).background(item.priority.swiftUIColor.opacity(0.12), in: Capsule())
                    }
                }
                if !cardProperties.isEmpty { propertyChipsSection }
                if !item.subtasks.isEmpty { subtaskProgressBar }
                Spacer(minLength: 2)
                footerStrip
            }.padding(12)
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 150 : 185, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(NotionSurfaceStyle.cardBackground(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(isHovering ? accentColor.opacity(0.45) : NotionSurfaceStyle.border(colorScheme), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.26 : (isHovering ? 0.09 : 0.04)), radius: isHovering ? 8 : 3, x: 0, y: isHovering ? 3 : 1)
        .offset(y: isHovering ? -1.5 : 0).scaleEffect(isHovering ? 1.01 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous)).workspacePointingHand()
        .onTapGesture { store.openItemDetail(item) }
        .onHover { h in withAnimation(AexusMotion.microHover) { isHovering = h } }
        .contextMenu {
            Button(L10n.t("打开详情", "Open Details")) { store.openItemDetail(item) }
            Button(item.isCompleted ? L10n.t("标记为未完成", "Mark Incomplete") : L10n.t("标记为已完成", "Mark Completed")) { store.toggleItemCompleted(id: item.id) }
            Button(item.isFlagged ? L10n.t("取消标旗", "Remove Flag") : L10n.t("标旗项目", "Flag Item")) { var u = item; u.isFlagged.toggle(); store.saveItem(u) }
            Menu(L10n.t("移动至阶段", "Move to Stage")) { ForEach(database.sortedColumns) { col in Button(col.localizedDisplayName) { store.moveItemToColumn(itemId: item.id, columnId: col.id) } } }
            if let noteId = item.linkedNoteId { Button(L10n.t("打开关联笔记", "Open Linked Note")) { store.onOpenLinkedNote?(noteId) } }
            Divider()
            Button(L10n.t("删除卡片", "Delete Card"), role: .destructive) { store.deleteItem(id: item.id) }
        }
    }

    private var coverBanner: some View {
        let explicit = !(item.coverColorHex ?? "").isEmpty
        return ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [coverBaseColor.opacity(explicit ? 0.34 : 0.18), coverBaseColor.opacity(explicit ? 0.14 : 0.06)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).frame(height: compact ? 26 : 36)
            if item.isFlagged {
                HStack(spacing: 3) { Image(systemName: "flag.fill").font(.system(size: 9)); Text(L10n.t("已标旗", "Flagged")).font(.system(size: 9.5, weight: .semibold)) }
                    .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Color(wsHex: "#FF9500"), in: Capsule()).padding(6)
            }
        }
    }

    @ViewBuilder
    private var propertyChipsSection: some View {
        let populated = cardProperties.compactMap { s -> (DatabasePropertySchema, PropertyValue)? in
            guard let v = item.propertyValues[s.id], !v.localizedDisplayText(schema: s).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (s, v)
        }
        if !populated.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) { ForEach(populated, id: \.0.id) { propertyChip(schema: $0.0, value: $0.1) } }
            }
        }
    }

    @ViewBuilder
    private func propertyChip(schema: DatabasePropertySchema, value: PropertyValue) -> some View {
        switch value {
        case .select(let id): if let opt = schema.options.first(where: { $0.id == id }) { optionChip(opt) }
        case .multiSelect(let ids): ForEach(schema.options.filter { ids.contains($0.id) }) { optionChip($0) }
        case .checkbox(let flag):
            HStack(spacing: 3) { Image(systemName: flag ? "checkmark.square.fill" : "square").font(.system(size: 9)); Text(schema.name).font(.system(size: 10, weight: .medium)) }
                .foregroundStyle(flag ? accentColor : .secondary).padding(.horizontal, 6).padding(.vertical, 2).background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
        case .date(let d): if let d { neutralChip(L10n.t("\(schema.name)：\(NotionSurfaceStyle.shortDateText(d))", "\(schema.name): \(NotionSurfaceStyle.shortDateText(d))")) }
        case .number(let n): neutralChip(L10n.t("\(schema.name)：\(NotionSurfaceStyle.formatNumber(n))", "\(schema.name): \(NotionSurfaceStyle.formatNumber(n))"), rounded: true)
        default: neutralChip(L10n.t("\(schema.name)：\(value.localizedDisplayText(schema: schema))", "\(schema.name): \(value.localizedDisplayText(schema: schema))"))
        }
    }

    private func optionChip(_ opt: PropertyOption) -> some View {
        let c = Color(wsHex: opt.colorHex)
        return Text(opt.label).font(.system(size: 10, weight: .medium)).foregroundStyle(c).padding(.horizontal, 6).padding(.vertical, 2).background(c.opacity(0.14), in: Capsule())
    }
    private func neutralChip(_ text: String, rounded: Bool = false) -> some View {
        Text(text).font(.system(size: 10, weight: .medium, design: rounded ? .rounded : .default)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2).background(NotionSurfaceStyle.subtleFill(colorScheme), in: Capsule())
    }

    private var subtaskProgressBar: some View {
        let done = item.completedSubtaskCount, total = item.subtasks.count
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Image(systemName: "checklist").font(.system(size: 9.5)).foregroundStyle(.secondary)
                Text(L10n.t("\(done)/\(total) 项子任务", "\(done)/\(total) subtasks")).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                Spacer()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(NotionSurfaceStyle.subtleFill(colorScheme))
                    Capsule().fill(done == total ? Color(wsHex: "#34C759") : accentColor).frame(width: max(0, geo.size.width * (total > 0 ? Double(done) / Double(total) : 0)))
                }
            }.frame(height: 4)
        }
    }

    @ViewBuilder
    private var footerStrip: some View {
        if item.dueDate != nil || item.linkedNoteId != nil || !item.tags.isEmpty {
            HStack(spacing: 6) {
                if let due = item.dueDate {
                    let overdue = item.isOverdue()
                    HStack(spacing: 3) {
                        Image(systemName: overdue ? "exclamationmark.circle.fill" : "calendar").font(.system(size: 9.5))
                        Text(NotionSurfaceStyle.shortDateText(due, includeTime: item.hasTime)).font(.system(size: 10.5, weight: overdue ? .semibold : .medium))
                    }.foregroundStyle(overdue ? NotionSurfaceStyle.overdueColor : .secondary).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(overdue ? NotionSurfaceStyle.overdueColor.opacity(0.11) : NotionSurfaceStyle.subtleFill(colorScheme)))
                }
                if let noteId = item.linkedNoteId {
                    Button { store.onOpenLinkedNote?(noteId) } label: {
                        HStack(spacing: 3) { Image(systemName: "doc.text").font(.system(size: 9.5)); Text(L10n.t("笔记", "Note")).font(.system(size: 10.5, weight: .medium)) }
                            .foregroundStyle(accentColor).padding(.horizontal, 6).padding(.vertical, 2).background(accentColor.opacity(0.11), in: Capsule())
                    }.buttonStyle(.plain).workspacePointingHand()
                }
                Spacer(minLength: 0)
                if let firstTag = item.tags.first { Text("#\(firstTag)").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}
