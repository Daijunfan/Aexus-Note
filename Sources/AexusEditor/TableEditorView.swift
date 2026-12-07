import SwiftUI
import AppKit
import AexusCore

/// Coordinate identifying a single cell inside a `TableData` grid.
public struct TableCellCoordinate: Hashable, Sendable {
    public var row: Int
    public var column: Int
    public init(row: Int, column: Int) { self.row = row; self.column = column }
}

// MARK: - TableData Pure Editing & Export Helpers

public extension TableData {
    mutating func normalizeGrid() {
        if rows.isEmpty { rows = [["", ""], ["", ""]] }
        let cols = max(1, rows.map(\.count).max() ?? 1)
        for i in rows.indices where rows[i].count < cols { rows[i].append(contentsOf: Array(repeating: "", count: cols - rows[i].count)) }
        if var w = columnWidths {
            if w.count < cols { w.append(contentsOf: Array(repeating: 140, count: cols - w.count)) }
            else if w.count > cols { w = Array(w.prefix(cols)) }
            columnWidths = w
        }
    }

    func normalized() -> TableData { var c = self; c.normalizeGrid(); return c }

    func cellValue(row: Int, column: Int) -> String {
        rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : ""
    }

    mutating func setCellValue(_ value: String, row: Int, column: Int) {
        guard row >= 0, column >= 0 else { return }
        normalizeGrid()
        let cols = max(columnCount, column + 1)
        while rows.count <= row { rows.append(Array(repeating: "", count: cols)) }
        for i in rows.indices where rows[i].count < cols { rows[i].append(contentsOf: Array(repeating: "", count: cols - rows[i].count)) }
        rows[row][column] = value
    }

    mutating func insertRow(at index: Int? = nil, values: [String]? = nil) {
        normalizeGrid()
        let cols = max(1, columnCount), idx = max(0, min(index ?? rows.count, rows.count))
        var newRow = values ?? Array(repeating: "", count: cols)
        if newRow.count < cols { newRow.append(contentsOf: Array(repeating: "", count: cols - newRow.count)) }
        else if newRow.count > cols { newRow = Array(newRow.prefix(cols)) }
        rows.insert(newRow, at: idx)
    }

    @discardableResult mutating func deleteRow(at index: Int) -> Bool {
        normalizeGrid(); guard rows.count > 1, rows.indices.contains(index) else { return false }
        rows.remove(at: index); return true
    }

    @discardableResult mutating func moveRow(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        normalizeGrid(); guard rows.indices.contains(sourceIndex), rows.indices.contains(destinationIndex), sourceIndex != destinationIndex else { return false }
        rows.insert(rows.remove(at: sourceIndex), at: destinationIndex); return true
    }

    @discardableResult mutating func duplicateRow(at index: Int) -> Bool {
        normalizeGrid(); guard rows.indices.contains(index) else { return false }
        rows.insert(rows[index], at: index + 1); return true
    }

    mutating func insertColumn(at index: Int? = nil, values: [String]? = nil) {
        normalizeGrid(); let cols = max(1, columnCount), idx = max(0, min(index ?? cols, cols))
        for r in rows.indices { rows[r].insert((values != nil && r < values!.count) ? values![r] : "", at: idx) }
        if var w = columnWidths { w.insert(140, at: max(0, min(idx, w.count))); columnWidths = w }
    }

    @discardableResult mutating func deleteColumn(at index: Int) -> Bool {
        normalizeGrid(); guard columnCount > 1, (0..<columnCount).contains(index) else { return false }
        for r in rows.indices where rows[r].indices.contains(index) { rows[r].remove(at: index) }
        if var w = columnWidths, w.indices.contains(index) { w.remove(at: index); columnWidths = w }
        return true
    }

    @discardableResult mutating func moveColumn(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        normalizeGrid(); let cols = columnCount
        guard (0..<cols).contains(sourceIndex), (0..<cols).contains(destinationIndex), sourceIndex != destinationIndex else { return false }
        for r in rows.indices { rows[r].insert(rows[r].remove(at: sourceIndex), at: destinationIndex) }
        if var w = columnWidths, w.count == cols { w.insert(w.remove(at: sourceIndex), at: destinationIndex); columnWidths = w }
        return true
    }

    mutating func sortByColumn(_ columnIndex: Int, ascending: Bool = true) {
        normalizeGrid(); guard (0..<columnCount).contains(columnIndex) else { return }
        let start = hasHeaderRow && rows.count > 1 ? 1 : 0; guard start < rows.count else { return }
        let sorted = rows[start...].sorted { lhs, rhs in
            let a = lhs[columnIndex].trimmingCharacters(in: .whitespacesAndNewlines), b = rhs[columnIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            if let na = Double(a), let nb = Double(b), na != nb { return ascending ? na < nb : na > nb }
            let cmp = a.localizedStandardCompare(b)
            return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
        rows = Array(rows[..<start]) + sorted
    }

    func nextCell(after coord: TableCellCoordinate, reverse: Bool = false) -> TableCellCoordinate? {
        let g = normalized(); let (rc, cc) = (g.rowCount, g.columnCount)
        guard rc > 0, cc > 0, (0..<rc).contains(coord.row), (0..<cc).contains(coord.column) else { return nil }
        let n = coord.row * cc + coord.column + (reverse ? -1 : 1)
        return (0..<(rc * cc)).contains(n) ? TableCellCoordinate(row: n / cc, column: n % cc) : nil
    }

    func toMarkdown() -> String {
        let g = normalized(); let cols = g.columnCount; guard cols > 0, !g.rows.isEmpty else { return "" }
        let esc: (String) -> String = { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\r\n", with: "<br>").replacingOccurrences(of: "\n", with: "<br>") }
        let fmt: ([String]) -> String = { "| " + $0.joined(separator: " | ") + " |" }
        let sep = fmt(Array(repeating: "---", count: cols))
        var lines = g.hasHeaderRow ? [fmt(g.rows[0].map(esc)), sep] : [fmt(Array(repeating: "", count: cols)), sep]
        lines.append(contentsOf: (g.hasHeaderRow ? Array(g.rows.dropFirst()) : g.rows).map { fmt($0.map(esc)) })
        return lines.joined(separator: "\n")
    }

    func toCSV() -> String {
        let g = normalized(); guard !g.rows.isEmpty else { return "" }
        return g.rows.map { row in
            row.map { raw in
                guard raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") else { return raw }
                return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
            }.joined(separator: ",")
        }.joined(separator: "\n")
    }

    func toConvertibleText() -> String {
        normalized().rows.map { $0.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\t") }.joined(separator: "\n")
    }
}

// MARK: - TableEditorView

public struct TableEditorView: View {
    @Binding public var data: TableData
    public let isReadOnly: Bool
    public let zoomScale: CGFloat
    public let onDeleteBlock: (() -> Void)?
    public let onConvertToText: ((String) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var focusedCell: TableCellCoordinate?
    @State private var isHoveringTable = false
    @State private var hoveredRow: Int?
    @State private var hoveredColumn: Int?
    @State private var feedbackMessage: String?
    @State private var feedbackTask: DispatchWorkItem?

    private let accentGold = Color(red: 0.898, green: 0.663, blue: 0.0)
    private let rowHandleWidth: CGFloat = 24
    private let columnHandleHeight: CGFloat = 20

    public init(
        data: Binding<TableData>, isReadOnly: Bool = false, zoomScale: CGFloat = 1.0,
        onDeleteBlock: (() -> Void)? = nil, onConvertToText: ((String) -> Void)? = nil
    ) {
        self._data = data; self.isReadOnly = isReadOnly
        self.zoomScale = AppSettings.clampedZoomScale(zoomScale)
        self.onDeleteBlock = onDeleteBlock; self.onConvertToText = onConvertToText
    }

    private var normalizedGrid: TableData { data.normalized() }
    private var rowCount: Int { max(1, normalizedGrid.rowCount) }
    private var columnCount: Int { max(1, normalizedGrid.columnCount) }
    private var shouldShowControls: Bool { isHoveringTable || focusedCell != nil || feedbackMessage != nil }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !isReadOnly || feedbackMessage != nil {
                topActionBar.opacity(shouldShowControls ? 1 : 0).offset(y: shouldShowControls ? 0 : 2)
                    .animation(AexusMotion.microHover, value: shouldShowControls)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !isReadOnly {
                            HStack(spacing: 0) {
                                Spacer().frame(width: rowHandleWidth + 4)
                                HStack(spacing: 0) {
                                    ForEach(0..<columnCount, id: \.self) { col in columnHandle(for: col).frame(minWidth: columnMinWidth(col), maxWidth: .infinity) }
                                }
                            }.frame(height: columnHandleHeight).opacity(shouldShowControls ? 1 : 0).animation(AexusMotion.microHover, value: shouldShowControls)
                        }
                        HStack(alignment: .top, spacing: 4) {
                            if !isReadOnly {
                                VStack(spacing: 0) {
                                    ForEach(0..<rowCount, id: \.self) { row in rowHandle(for: row).frame(width: rowHandleWidth).frame(minHeight: 34, maxHeight: .infinity) }
                                }.opacity(shouldShowControls ? 1 : 0).animation(AexusMotion.microHover, value: shouldShowControls)
                            }
                            tableGridView
                        }
                        if !isReadOnly && shouldShowControls {
                            HStack(spacing: 0) {
                                Spacer().frame(width: rowHandleWidth + 4)
                                Button { withAnimation(AexusMotion.snappySpring) { addRowAtEnd(focusFirstCell: true) } } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                                        Text(L10n.t("添加行", "Add Row")).font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundStyle(AexusTokens.secondaryInk).frame(maxWidth: .infinity).frame(height: 24)
                                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                                    .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
                                }
                                .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.985, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                                .aexusPointingHand().help(L10n.t("在底部插入新行", "Insert a new row at the bottom"))
                            }.transition(.opacity)
                        }
                    }
                    if !isReadOnly && shouldShowControls {
                        Button { withAnimation(AexusMotion.snappySpring) { addColumnAtEnd(focusTopCell: true) } } label: {
                            Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(AexusTokens.secondaryInk)
                                .frame(width: 24).frame(maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
                        }
                        .buttonStyle(AexusTactileButtonStyle(pressedScale: 0.98, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true))
                        .aexusPointingHand().padding(.top, columnHandleHeight + 4).padding(.bottom, 28)
                        .help(L10n.t("在右侧插入新列", "Insert a new column on the right")).transition(.opacity)
                    }
                }
            }
        }
        .padding(.vertical, 6).animation(AexusMotion.microHover, value: isHoveringTable)
        .onHover { h in isHoveringTable = h; if !h { hoveredRow = nil; hoveredColumn = nil } }
        .onAppear { if data.rows.isEmpty || data.rows.contains(where: { $0.count != data.columnCount }) { data = data.normalized() } }
        .onDisappear { feedbackTask?.cancel(); feedbackTask = nil }
    }

    private func columnMinWidth(_ column: Int) -> CGFloat {
        if let widths = data.columnWidths, widths.indices.contains(column) { return max(96, widths[column]) }
        return columnCount <= 3 ? 165 : 132
    }

    // MARK: - Subviews

    private var topActionBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "tablecells").font(.system(size: 11, weight: .semibold)).foregroundStyle(accentGold)
                Text("\(rowCount) × \(columnCount)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(AexusTokens.secondaryInk)
            }.padding(.horizontal, 8).padding(.vertical, 3.5).background(AexusTokens.subtleControlFill, in: Capsule()).overlay(Capsule().strokeBorder(AexusTokens.hairline, lineWidth: 0.65))

            if !isReadOnly {
                toolbarAddPill(L10n.t("行", "Row"), help: L10n.t("在末尾添加行", "Append row")) { addRowAtEnd(focusFirstCell: true) }
                toolbarAddPill(L10n.t("列", "Col"), help: L10n.t("在末尾添加列", "Append column")) { addColumnAtEnd(focusTopCell: true) }
                Button { withAnimation(AexusMotion.snappySpring) { mutateData { $0.hasHeaderRow.toggle(); return nil } } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: data.hasHeaderRow ? "checkmark.square.fill" : "square").font(.system(size: 11, weight: .semibold)).foregroundStyle(data.hasHeaderRow ? accentGold : AexusTokens.secondaryInk)
                        Text(L10n.t("表头", "Header")).font(.system(size: 11, weight: .medium)).foregroundStyle(data.hasHeaderRow ? AexusTokens.primaryInk : AexusTokens.secondaryInk)
                    }.padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(data.hasHeaderRow ? accentGold.opacity(0.12) : Color.clear))
                }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(L10n.t("切换标题行样式", "Toggle styled header row"))
            }
            Spacer()
            if let feedbackMessage {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 10.5, weight: .semibold))
                    Text(feedbackMessage).font(.system(size: 11, weight: .semibold))
                }.foregroundStyle(accentGold).padding(.horizontal, 8).padding(.vertical, 3).background(accentGold.opacity(0.12), in: Capsule()).transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
            Menu { tableActionMenuItems(includeHeaderToggle: true) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 13.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk).frame(width: 24, height: 24)
            }.menuStyle(.borderlessButton).fixedSize().aexusPointingHand().help(L10n.t("表格操作", "Table Actions"))
        }.padding(.leading, isReadOnly ? 0 : rowHandleWidth + 4)
    }

    private func toolbarAddPill(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(AexusMotion.snappySpring) { action() } } label: {
            Label(title, systemImage: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(AexusTokens.primaryInk)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).fill(AexusTokens.subtleControlFill))
                .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.xs, style: .continuous).strokeBorder(AexusTokens.hairline, lineWidth: 0.7))
        }.buttonStyle(AexusTactileButtonStyle(pressedScale: 0.96, cornerRadius: AexusTokens.Radius.xs, showHoverBackground: true)).aexusPointingHand().help(help)
    }

    @ViewBuilder
    private func tableActionMenuItems(includeHeaderToggle: Bool) -> some View {
        Button { copyToPasteboard(data.toMarkdown(), label: L10n.t("已拷贝 Markdown", "Copied Markdown")) } label: { Label(L10n.t("拷贝为 Markdown", "Copy as Markdown"), systemImage: "doc.on.doc") }
        Button { copyToPasteboard(data.toCSV(), label: L10n.t("已拷贝 CSV", "Copied CSV")) } label: { Label(L10n.t("拷贝为 CSV", "Copy as CSV"), systemImage: "tablecells.badge.ellipsis") }
        if !isReadOnly {
            if includeHeaderToggle {
                Divider()
                Button { mutateData { $0.hasHeaderRow.toggle(); return nil } } label: {
                    Label(data.hasHeaderRow ? L10n.t("关闭标题行", "Disable Header Row") : L10n.t("启用标题行", "Enable Header Row"), systemImage: "rectangle.topthird.inset.filled")
                }
            }
            if let onConvertToText {
                if !includeHeaderToggle { Divider() }
                Button { onConvertToText(data.toConvertibleText()) } label: { Label(L10n.t("转换为文本", "Convert to Text"), systemImage: "text.alignleft") }
            }
            if let onDeleteBlock {
                Divider()
                Button(role: .destructive, action: onDeleteBlock) { Label(L10n.t("删除表格", "Delete Table"), systemImage: "trash") }
            }
        }
    }

    private var tableGridView: some View {
        let headerBg = accentGold.opacity(colorScheme == .dark ? 0.15 : 0.09)
        let hoverBg = colorScheme == .dark ? Color.white.opacity(0.045) : accentGold.opacity(0.045)
        return VStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<columnCount, id: \.self) { col in
                        cellView(row: row, column: col).frame(minWidth: columnMinWidth(col), maxWidth: .infinity, minHeight: 35, alignment: .topLeading)
                        if col < columnCount - 1 { Rectangle().fill(AexusTokens.hairline).frame(width: 0.85) }
                    }
                }
                .background(row == 0 && data.hasHeaderRow ? headerBg : (hoveredRow == row && !isReadOnly ? hoverBg : AexusTokens.elevatedCard))
                .animation(AexusMotion.microHover, value: hoveredRow == row).onHover { if $0 { hoveredRow = row } }
                if row < rowCount - 1 {
                    let isHdr = row == 0 && data.hasHeaderRow
                    Rectangle().fill(isHdr ? AexusTokens.glassBorder : AexusTokens.hairline).frame(height: isHdr ? 1.0 : 0.85)
                }
            }
        }
        .background(AexusTokens.elevatedCard)
        .clipShape(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(isHoveringTable ? AexusTokens.glassBorder : AexusTokens.hairline, lineWidth: isHoveringTable ? 1.0 : 0.85))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? (isHoveringTable ? 0.22 : 0.14) : (isHoveringTable ? 0.06 : 0.025)), radius: isHoveringTable ? 8 : 4, x: 0, y: isHoveringTable ? 3 : 1)
        .contextMenu { tableActionMenuItems(includeHeaderToggle: false) }
    }

    private func cellView(row: Int, column: Int) -> some View {
        let coord = TableCellCoordinate(row: row, column: column)
        let isFocused = focusedCell == coord, isHeader = row == 0 && data.hasHeaderRow
        let cellFontSize = max(9.0, (13.5 * zoomScale * 2.0).rounded() / 2.0)
        return ZStack(alignment: .topLeading) {
            if isReadOnly {
                Text(normalizedGrid.cellValue(row: row, column: column)).font(.system(size: cellFontSize, weight: isHeader ? .semibold : .regular))
                    .foregroundStyle(.primary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7).textSelection(.enabled)
            } else {
                TableCellTextField(
                    text: Binding(get: { data.cellValue(row: row, column: column) }, set: { v in mutateData { $0.setCellValue(v, row: row, column: column); return nil } }),
                    isHeader: isHeader, isFocused: isFocused, fontSize: cellFontSize,
                    onFocusChanged: { if $0 { focusedCell = coord } else if focusedCell == coord { focusedCell = nil } },
                    onTab: { handleTab(from: coord, reverse: $0) }, onReturn: { handleReturn(from: coord) }, onArrowVertical: { handleVerticalArrow(from: coord, delta: $0) }
                ).padding(.horizontal, 8).padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle()).onTapGesture { if !isReadOnly { focusedCell = coord } }
        .onHover { if $0 { hoveredRow = row; hoveredColumn = column } }
        .overlay(Rectangle().stroke(isFocused && !isReadOnly ? accentGold : Color.clear, lineWidth: 1.5))
    }

    private func rowHandle(for row: Int) -> some View {
        Menu {
            Button { mutateData { $0.insertRow(at: row); return TableCellCoordinate(row: row, column: 0) } } label: { Label(L10n.t("在上方插入行", "Insert Row Above"), systemImage: "arrow.up.to.line") }
            Button { mutateData { $0.insertRow(at: row + 1); return TableCellCoordinate(row: row + 1, column: 0) } } label: { Label(L10n.t("在下方插入行", "Insert Row Below"), systemImage: "arrow.down.to.line") }
            Button { mutateData { $0.duplicateRow(at: row); return TableCellCoordinate(row: row + 1, column: 0) } } label: { Label(L10n.t("复制该行", "Duplicate Row"), systemImage: "plus.square.on.square") }
            Divider()
            Button { mutateData { $0.moveRow(from: row, to: row - 1) ? TableCellCoordinate(row: row - 1, column: focusedCell?.column ?? 0) : nil } } label: { Label(L10n.t("上移行", "Move Row Up"), systemImage: "arrow.up") }.disabled(row == 0)
            Button { mutateData { $0.moveRow(from: row, to: row + 1) ? TableCellCoordinate(row: row + 1, column: focusedCell?.column ?? 0) : nil } } label: { Label(L10n.t("下移行", "Move Row Down"), systemImage: "arrow.down") }.disabled(row >= rowCount - 1)
            Divider()
            Button(role: .destructive) { mutateData { $0.deleteRow(at: row) ? TableCellCoordinate(row: min(row, $0.rowCount - 1), column: 0) : nil } } label: { Label(L10n.t("删除行", "Delete Row"), systemImage: "trash") }.disabled(rowCount <= 1)
        } label: { handleGlyph(isActive: hoveredRow == row || focusedCell?.row == row, width: 18, height: 22, vertical: true) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).aexusPointingHand().help(L10n.t("第 \(row + 1) 行选项", "Row \(row + 1) Options"))
    }

    private func columnHandle(for col: Int) -> some View {
        Menu {
            Button { mutateData { $0.insertColumn(at: col); return TableCellCoordinate(row: 0, column: col) } } label: { Label(L10n.t("在左侧插入列", "Insert Column Left"), systemImage: "arrow.left.to.line") }
            Button { mutateData { $0.insertColumn(at: col + 1); return TableCellCoordinate(row: 0, column: col + 1) } } label: { Label(L10n.t("在右侧插入列", "Insert Column Right"), systemImage: "arrow.right.to.line") }
            Divider()
            Button { mutateData { $0.moveColumn(from: col, to: col - 1) ? TableCellCoordinate(row: focusedCell?.row ?? 0, column: col - 1) : nil } } label: { Label(L10n.t("左移列", "Move Column Left"), systemImage: "arrow.left") }.disabled(col == 0)
            Button { mutateData { $0.moveColumn(from: col, to: col + 1) ? TableCellCoordinate(row: focusedCell?.row ?? 0, column: col + 1) : nil } } label: { Label(L10n.t("右移列", "Move Column Right"), systemImage: "arrow.right") }.disabled(col >= columnCount - 1)
            Divider()
            Button { mutateData { $0.sortByColumn(col, ascending: true); return nil } } label: { Label(L10n.t("升序排列 (A→Z)", "Sort Ascending (A→Z)"), systemImage: "arrow.up.arrow.down") }
            Button { mutateData { $0.sortByColumn(col, ascending: false); return nil } } label: { Label(L10n.t("降序排列 (Z→A)", "Sort Descending (Z→A)"), systemImage: "arrow.up.arrow.down") }
            Divider()
            Button(role: .destructive) { mutateData { $0.deleteColumn(at: col) ? TableCellCoordinate(row: 0, column: min(col, $0.columnCount - 1)) : nil } } label: { Label(L10n.t("删除列", "Delete Column"), systemImage: "trash") }.disabled(columnCount <= 1)
        } label: { handleGlyph(isActive: hoveredColumn == col || focusedCell?.column == col, width: 26, height: 14, vertical: false) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth: .infinity).aexusPointingHand().help(L10n.t("第 \(col + 1) 列选项", "Column \(col + 1) Options"))
    }

    private func handleGlyph(isActive: Bool, width: CGFloat, height: CGFloat, vertical: Bool) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(isActive ? accentGold.opacity(0.28) : AexusTokens.subtleControlFill).frame(width: width, height: height)
            .overlay(Image(systemName: "ellipsis").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(vertical ? 90 : 0)).foregroundStyle(isActive ? accentGold : .secondary))
    }

    // MARK: - Navigation & Mutations

    private func mutateData(_ edit: (inout TableData) -> TableCellCoordinate?) {
        var copy = data.normalized(); let next = edit(&copy); data = copy; if let next { focusedCell = next }
    }

    private func handleTab(from coord: TableCellCoordinate, reverse: Bool) {
        if let t = data.nextCell(after: coord, reverse: reverse) { focusedCell = t } else if !reverse && !isReadOnly { addRowAtEnd(focusFirstCell: true) }
    }

    private func handleReturn(from coord: TableCellCoordinate) {
        if coord.row + 1 < rowCount { focusedCell = TableCellCoordinate(row: coord.row + 1, column: coord.column) }
        else if !isReadOnly { mutateData { $0.insertRow(); return TableCellCoordinate(row: $0.rowCount - 1, column: coord.column) } }
    }

    private func handleVerticalArrow(from coord: TableCellCoordinate, delta: Int) {
        let nextRow = coord.row + delta; if (0..<rowCount).contains(nextRow) { focusedCell = TableCellCoordinate(row: nextRow, column: coord.column) }
    }

    private func addRowAtEnd(focusFirstCell: Bool) { mutateData { $0.insertRow(); return focusFirstCell ? TableCellCoordinate(row: $0.rowCount - 1, column: 0) : nil } }
    private func addColumnAtEnd(focusTopCell: Bool) { mutateData { $0.insertColumn(); return focusTopCell ? TableCellCoordinate(row: 0, column: $0.columnCount - 1) : nil } }

    private func copyToPasteboard(_ content: String, label: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(content, forType: .string)
        feedbackTask?.cancel(); withAnimation { feedbackMessage = label }
        let task = DispatchWorkItem { withAnimation { feedbackMessage = nil } }
        feedbackTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: task)
    }
}

// MARK: - AppKit-Backed Cell Field

private final class AutoGrowingTableNSTextField: NSTextField {
    override var intrinsicContentSize: NSSize {
        guard let cell else { return super.intrinsicContentSize }
        let measured = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: bounds.width > 20 ? bounds.width : 140, height: .greatestFiniteMagnitude))
        return NSSize(width: NSView.noIntrinsicMetric, height: max(20, ceil(measured.height)))
    }
    override func textDidChange(_ notification: Notification) { super.textDidChange(notification); invalidateIntrinsicContentSize() }
}

private struct TableCellTextField: NSViewRepresentable {
    @Binding var text: String
    let isHeader: Bool; let isFocused: Bool; let fontSize: CGFloat
    let onFocusChanged: (Bool) -> Void; let onTab: (Bool) -> Void; let onReturn: () -> Void; let onArrowVertical: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> AutoGrowingTableNSTextField {
        let f = AutoGrowingTableNSTextField(string: text)
        f.isBordered = false; f.isBezeled = false; f.drawsBackground = false; f.focusRingType = .none
        f.usesSingleLineMode = false; f.lineBreakMode = .byWordWrapping; f.cell?.wraps = true; f.cell?.isScrollable = false
        f.font = NSFont.systemFont(ofSize: fontSize, weight: isHeader ? .semibold : .regular)
        f.textColor = .labelColor; f.delegate = context.coordinator
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); f.setContentHuggingPriority(.required, for: .vertical)
        return f
    }

    func updateNSView(_ nsView: AutoGrowingTableNSTextField, context: Context) {
        context.coordinator.parent = self
        let font = NSFont.systemFont(ofSize: fontSize, weight: isHeader ? .semibold : .regular)
        if nsView.font != font { nsView.font = font; nsView.invalidateIntrinsicContentSize() }
        if nsView.stringValue != text { nsView.stringValue = text; nsView.invalidateIntrinsicContentSize() }
        if isFocused {
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                if window.firstResponder !== nsView && ((window.firstResponder as? NSTextView)?.delegate as? NSTextField !== nsView) {
                    window.makeFirstResponder(nsView)
                    if let fe = nsView.currentEditor() { fe.selectedRange = NSRange(location: (nsView.stringValue as NSString).length, length: 0) }
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TableCellTextField
        init(parent: TableCellTextField) { self.parent = parent }
        func controlTextDidBeginEditing(_ obj: Notification) { parent.onFocusChanged(true) }
        func controlTextDidEndEditing(_ obj: Notification) { parent.onFocusChanged(false) }
        func controlTextDidChange(_ obj: Notification) { if let f = obj.object as? NSTextField, parent.text != f.stringValue { parent.text = f.stringValue } }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.insertTab(_:)): parent.onTab(false); return true
            case #selector(NSResponder.insertBacktab(_:)): parent.onTab(true); return true
            case #selector(NSResponder.insertNewline(_:)):
                if (NSApp.currentEvent?.modifierFlags ?? []).contains(.option) { textView.insertNewlineIgnoringFieldEditor(nil) } else { parent.onReturn() }
                return true
            case #selector(NSResponder.moveUp(_:)):
                if textView.selectedRange().location == 0 || !textView.string.contains("\n") { parent.onArrowVertical(-1); return true }
            case #selector(NSResponder.moveDown(_:)):
                if textView.selectedRange().location >= (textView.string as NSString).length || !textView.string.contains("\n") { parent.onArrowVertical(1); return true }
            default: break
            }
            return false
        }
    }
}
