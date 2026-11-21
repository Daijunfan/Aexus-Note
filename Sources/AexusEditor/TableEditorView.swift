import SwiftUI
import AppKit
import AexusCore

/// Coordinate identifying a single cell inside a `TableData` grid.
public struct TableCellCoordinate: Hashable, Sendable {
    public var row: Int
    public var column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }
}

// MARK: - TableData Pure Editing & Export Helpers

public extension TableData {
    /// Ensures the table has at least 1x1 dimensions and rectangular rows.
    mutating func normalizeGrid() {
        if rows.isEmpty {
            rows = [["", ""], ["", ""]]
        }
        let targetCols = max(1, rows.map(\.count).max() ?? 1)
        for index in rows.indices {
            if rows[index].count < targetCols {
                rows[index].append(contentsOf: Array(repeating: "", count: targetCols - rows[index].count))
            }
        }
        if var widths = columnWidths {
            if widths.count < targetCols {
                widths.append(contentsOf: Array(repeating: 140, count: targetCols - widths.count))
            } else if widths.count > targetCols {
                widths = Array(widths.prefix(targetCols))
            }
            columnWidths = widths
        }
    }

    /// Returns a rectangular, non-empty copy of the table.
    func normalized() -> TableData {
        var copy = self
        copy.normalizeGrid()
        return copy
    }

    /// Safely reads a cell's string value, returning `""` if out of bounds.
    func cellValue(row: Int, column: Int) -> String {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else {
            return ""
        }
        return rows[row][column]
    }

    /// Safely writes a cell's string value, expanding the grid if necessary.
    mutating func setCellValue(_ value: String, row: Int, column: Int) {
        guard row >= 0, column >= 0 else { return }
        normalizeGrid()
        let cols = max(columnCount, column + 1)
        while rows.count <= row {
            rows.append(Array(repeating: "", count: cols))
        }
        for idx in rows.indices where rows[idx].count < cols {
            rows[idx].append(contentsOf: Array(repeating: "", count: cols - rows[idx].count))
        }
        rows[row][column] = value
    }

    /// Inserts a row at `index` (clamped to `0...rows.count`, or appends when `nil`).
    mutating func insertRow(at index: Int? = nil, values: [String]? = nil) {
        normalizeGrid()
        let cols = max(1, columnCount)
        let insertionIndex = max(0, min(index ?? rows.count, rows.count))
        var newRow = values ?? Array(repeating: "", count: cols)
        if newRow.count < cols {
            newRow.append(contentsOf: Array(repeating: "", count: cols - newRow.count))
        } else if newRow.count > cols {
            newRow = Array(newRow.prefix(cols))
        }
        rows.insert(newRow, at: insertionIndex)
    }

    /// Deletes a row if more than one row remains.
    @discardableResult
    mutating func deleteRow(at index: Int) -> Bool {
        normalizeGrid()
        guard rows.count > 1, rows.indices.contains(index) else { return false }
        rows.remove(at: index)
        return true
    }

    /// Moves a row from `sourceIndex` to `destinationIndex`.
    @discardableResult
    mutating func moveRow(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        normalizeGrid()
        guard rows.indices.contains(sourceIndex),
              rows.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else {
            return false
        }
        let moved = rows.remove(at: sourceIndex)
        rows.insert(moved, at: destinationIndex)
        return true
    }

    /// Duplicates a row immediately beneath `index`.
    @discardableResult
    mutating func duplicateRow(at index: Int) -> Bool {
        normalizeGrid()
        guard rows.indices.contains(index) else { return false }
        rows.insert(rows[index], at: index + 1)
        return true
    }

    /// Inserts a column at `index` (clamped to `0...columnCount`, or appends when `nil`).
    mutating func insertColumn(at index: Int? = nil, values: [String]? = nil) {
        normalizeGrid()
        let cols = max(1, columnCount)
        let insertionIndex = max(0, min(index ?? cols, cols))
        for r in rows.indices {
            let value = (values != nil && r < values!.count) ? values![r] : ""
            rows[r].insert(value, at: insertionIndex)
        }
        if var widths = columnWidths {
            let clamped = max(0, min(insertionIndex, widths.count))
            widths.insert(140, at: clamped)
            columnWidths = widths
        }
    }

    /// Deletes a column if more than one column remains.
    @discardableResult
    mutating func deleteColumn(at index: Int) -> Bool {
        normalizeGrid()
        guard columnCount > 1, index >= 0, index < columnCount else { return false }
        for r in rows.indices where rows[r].indices.contains(index) {
            rows[r].remove(at: index)
        }
        if var widths = columnWidths, widths.indices.contains(index) {
            widths.remove(at: index)
            columnWidths = widths
        }
        return true
    }

    /// Moves a column from `sourceIndex` to `destinationIndex`.
    @discardableResult
    mutating func moveColumn(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        normalizeGrid()
        let cols = columnCount
        guard sourceIndex >= 0, sourceIndex < cols,
              destinationIndex >= 0, destinationIndex < cols,
              sourceIndex != destinationIndex else {
            return false
        }
        for r in rows.indices {
            let moved = rows[r].remove(at: sourceIndex)
            rows[r].insert(moved, at: destinationIndex)
        }
        if var widths = columnWidths, widths.count == cols {
            let movedWidth = widths.remove(at: sourceIndex)
            widths.insert(movedWidth, at: destinationIndex)
            columnWidths = widths
        }
        return true
    }

    /// Sorts data rows by the given column index (preserving row 0 when `hasHeaderRow` is true).
    mutating func sortByColumn(_ columnIndex: Int, ascending: Bool = true) {
        normalizeGrid()
        guard columnIndex >= 0, columnIndex < columnCount else { return }
        let startIndex = hasHeaderRow && rows.count > 1 ? 1 : 0
        guard startIndex < rows.count else { return }
        let header = Array(rows[..<startIndex])
        var body = Array(rows[startIndex...])
        body.sort { lhs, rhs in
            let a = lhs[columnIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let b = rhs[columnIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            if let numA = Double(a), let numB = Double(b), numA != numB {
                return ascending ? numA < numB : numA > numB
            }
            let cmp = a.localizedStandardCompare(b)
            return ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }
        rows = header + body
    }

    /// Computes the next or previous cell coordinate for Tab / Shift-Tab navigation.
    /// Returns `nil` when moving forward past the last cell or backward before `(0, 0)`.
    func nextCell(after coord: TableCellCoordinate, reverse: Bool = false) -> TableCellCoordinate? {
        let grid = normalized()
        let rCount = grid.rowCount
        let cCount = grid.columnCount
        guard rCount > 0, cCount > 0,
              coord.row >= 0, coord.row < rCount,
              coord.column >= 0, coord.column < cCount else {
            return nil
        }

        let linearIndex = coord.row * cCount + coord.column
        let nextIndex = reverse ? (linearIndex - 1) : (linearIndex + 1)
        guard nextIndex >= 0, nextIndex < rCount * cCount else {
            return nil
        }
        return TableCellCoordinate(row: nextIndex / cCount, column: nextIndex % cCount)
    }

    /// Exports the table as a GitHub-Flavored Markdown table string.
    func toMarkdown() -> String {
        let grid = normalized()
        let cols = grid.columnCount
        guard cols > 0, !grid.rows.isEmpty else { return "" }

        func escapeCell(_ raw: String) -> String {
            raw
                .replacingOccurrences(of: "|", with: "\\|")
                .replacingOccurrences(of: "\r\n", with: "<br>")
                .replacingOccurrences(of: "\n", with: "<br>")
        }

        var lines: [String] = []
        if grid.hasHeaderRow {
            let headerCells = grid.rows[0].map(escapeCell)
            lines.append("| " + headerCells.joined(separator: " | ") + " |")
            lines.append("| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |")
            for row in grid.rows.dropFirst() {
                lines.append("| " + row.map(escapeCell).joined(separator: " | ") + " |")
            }
        } else {
            lines.append("| " + Array(repeating: "", count: cols).joined(separator: " | ") + " |")
            lines.append("| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |")
            for row in grid.rows {
                lines.append("| " + row.map(escapeCell).joined(separator: " | ") + " |")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Exports the table as RFC 4180 compliant CSV.
    func toCSV() -> String {
        let grid = normalized()
        guard !grid.rows.isEmpty else { return "" }

        func escapeCSVField(_ raw: String) -> String {
            let needsQuotes = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r")
            guard needsQuotes else { return raw }
            let doubled = raw.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(doubled)\""
        }

        return grid.rows
            .map { row in row.map(escapeCSVField).joined(separator: ",") }
            .joined(separator: "\n")
    }

    /// Converts the table into clean readable plain text suitable for converting back into rich text paragraphs.
    func toConvertibleText() -> String {
        let grid = normalized()
        return grid.rows
            .map { row in
                row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .joined(separator: "\t")
            }
            .joined(separator: "\n")
    }
}

// MARK: - TableEditorView

/// Apple Notes-inspired inline grid table editor with keyboard navigation, row/column handles,
/// header row styling, and Markdown/CSV/Plain-Text export actions.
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
        data: Binding<TableData>,
        isReadOnly: Bool = false,
        zoomScale: CGFloat = 1.0,
        onDeleteBlock: (() -> Void)? = nil,
        onConvertToText: ((String) -> Void)? = nil
    ) {
        self._data = data
        self.isReadOnly = isReadOnly
        self.zoomScale = AppSettings.clampedZoomScale(zoomScale)
        self.onDeleteBlock = onDeleteBlock
        self.onConvertToText = onConvertToText
    }

    private var normalizedGrid: TableData {
        data.normalized()
    }

    private var rowCount: Int {
        max(1, normalizedGrid.rowCount)
    }

    private var columnCount: Int {
        max(1, normalizedGrid.columnCount)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.14)
    }

    private var headerBackgroundColor: Color {
        colorScheme == .dark
            ? accentGold.opacity(0.16)
            : accentGold.opacity(0.11)
    }

    private var cellBackgroundColor: Color {
        colorScheme == .dark
            ? Color(nsColor: .controlBackgroundColor).opacity(0.55)
            : Color(nsColor: .textBackgroundColor)
    }

    private var handleBackgroundColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.05)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !isReadOnly || feedbackMessage != nil {
                topActionBar
                    .opacity(shouldShowControls ? 1.0 : 0.0)
                    .animation(.easeInOut(duration: 0.15), value: shouldShowControls)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !isReadOnly {
                            HStack(spacing: 0) {
                                Spacer()
                                    .frame(width: rowHandleWidth + 4)

                                HStack(spacing: 0) {
                                    ForEach(0..<columnCount, id: \.self) { col in
                                        columnHandle(for: col)
                                            .frame(minWidth: columnMinWidth(col), maxWidth: .infinity)
                                    }
                                }
                            }
                            .frame(height: columnHandleHeight)
                            .opacity(shouldShowControls ? 1.0 : 0.0)
                            .animation(.easeInOut(duration: 0.15), value: shouldShowControls)
                        }

                        HStack(alignment: .top, spacing: 4) {
                            if !isReadOnly {
                                VStack(spacing: 0) {
                                    ForEach(0..<rowCount, id: \.self) { row in
                                        rowHandle(for: row)
                                            .frame(width: rowHandleWidth)
                                            .frame(minHeight: 34, maxHeight: .infinity)
                                    }
                                }
                                .opacity(shouldShowControls ? 1.0 : 0.0)
                                .animation(.easeInOut(duration: 0.15), value: shouldShowControls)
                            }

                            tableGridView
                        }

                        if !isReadOnly && shouldShowControls {
                            HStack(spacing: 0) {
                                Spacer().frame(width: rowHandleWidth + 4)
                                Button {
                                    addRowAtEnd(focusFirstCell: true)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 10, weight: .semibold))
                                        Text("Add Row")
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 22)
                                    .background(handleBackgroundColor, in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                .help("Insert a new row at the bottom")
                            }
                            .transition(.opacity)
                        }
                    }

                    if !isReadOnly && shouldShowControls {
                        Button {
                            addColumnAtEnd(focusTopCell: true)
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                                .frame(maxHeight: .infinity)
                                .background(handleBackgroundColor, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, columnHandleHeight + 4)
                        .padding(.bottom, 26)
                        .help("Insert a new column on the right")
                        .transition(.opacity)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .onHover { hovering in
            isHoveringTable = hovering
            if !hovering {
                hoveredRow = nil
                hoveredColumn = nil
            }
        }
        .onAppear {
            if data.rows.isEmpty || data.rows.contains(where: { $0.count != data.columnCount }) {
                var fixed = data
                fixed.normalizeGrid()
                data = fixed
            }
        }
        .onDisappear {
            feedbackTask?.cancel()
            feedbackTask = nil
        }
    }

    private var shouldShowControls: Bool {
        isHoveringTable || focusedCell != nil || feedbackMessage != nil
    }

    private func columnMinWidth(_ column: Int) -> CGFloat {
        if let widths = data.columnWidths, widths.indices.contains(column) {
            return max(96, widths[column])
        }
        return columnCount <= 3 ? 165 : 132
    }

    // MARK: - Subviews

    private var topActionBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "tablecells")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accentGold)
                Text("\(rowCount) × \(columnCount)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(handleBackgroundColor, in: Capsule())

            if !isReadOnly {
                Button {
                    addRowAtEnd(focusFirstCell: true)
                } label: {
                    Label("Row", systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    addColumnAtEnd(focusTopCell: true)
                } label: {
                    Label("Col", systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Toggle(isOn: Binding(
                    get: { data.hasHeaderRow },
                    set: { newValue in
                        var copy = data.normalized()
                        copy.hasHeaderRow = newValue
                        data = copy
                    }
                )) {
                    Text("Header")
                        .font(.system(size: 11, weight: .medium))
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }

            Spacer()

            if let feedbackMessage {
                Text(feedbackMessage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accentGold)
                    .transition(.opacity)
            }

            Menu {
                Button {
                    copyToPasteboard(data.toMarkdown(), label: "Copied Markdown")
                } label: {
                    Label("Copy as Markdown", systemImage: "doc.on.doc")
                }

                Button {
                    copyToPasteboard(data.toCSV(), label: "Copied CSV")
                } label: {
                    Label("Copy as CSV", systemImage: "tablecells.badge.ellipsis")
                }

                if !isReadOnly {
                    Divider()

                    Button {
                        var copy = data.normalized()
                        copy.hasHeaderRow.toggle()
                        data = copy
                    } label: {
                        Label(
                            data.hasHeaderRow ? "Disable Header Row" : "Enable Header Row",
                            systemImage: "rectangle.topthird.inset.filled"
                        )
                    }

                    if let onConvertToText {
                        Button {
                            onConvertToText(data.toConvertibleText())
                        } label: {
                            Label("Convert to Text", systemImage: "text.alignleft")
                        }
                    }

                    if let onDeleteBlock {
                        Divider()
                        Button(role: .destructive) {
                            onDeleteBlock()
                        } label: {
                            Label("Delete Table", systemImage: "trash")
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Table Actions")
        }
        .padding(.leading, isReadOnly ? 0 : rowHandleWidth + 4)
    }

    private var tableGridView: some View {
        VStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<columnCount, id: \.self) { col in
                        cellView(row: row, column: col)
                            .frame(minWidth: columnMinWidth(col), maxWidth: .infinity, minHeight: 34, alignment: .topLeading)

                        if col < columnCount - 1 {
                            Rectangle()
                                .fill(borderColor)
                                .frame(width: 1)
                        }
                    }
                }
                .background(rowBackground(for: row))
                .onHover { hovering in
                    if hovering { hoveredRow = row }
                }

                if row < rowCount - 1 {
                    Rectangle()
                        .fill(borderColor)
                        .frame(height: 1)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .contextMenu {
            Button("Copy as Markdown") {
                copyToPasteboard(data.toMarkdown(), label: "Copied Markdown")
            }
            Button("Copy as CSV") {
                copyToPasteboard(data.toCSV(), label: "Copied CSV")
            }
            if !isReadOnly, let onConvertToText {
                Divider()
                Button("Convert to Text") {
                    onConvertToText(data.toConvertibleText())
                }
            }
            if !isReadOnly, let onDeleteBlock {
                Divider()
                Button("Delete Table", role: .destructive) {
                    onDeleteBlock()
                }
            }
        }
    }

    private func rowBackground(for row: Int) -> Color {
        if row == 0 && data.hasHeaderRow {
            return headerBackgroundColor
        }
        if hoveredRow == row && !isReadOnly {
            return cellBackgroundColor.opacity(0.95)
        }
        return cellBackgroundColor
    }

    @ViewBuilder
    private func cellView(row: Int, column: Int) -> some View {
        let coord = TableCellCoordinate(row: row, column: column)
        let isFocused = focusedCell == coord
        let isHeader = row == 0 && data.hasHeaderRow

        ZStack(alignment: .topLeading) {
            let cellFontSize = max(9.0, (13.5 * zoomScale * 2.0).rounded() / 2.0)
            if isReadOnly {
                Text(normalizedGrid.cellValue(row: row, column: column))
                    .font(.system(size: cellFontSize, weight: isHeader ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .textSelection(.enabled)
            } else {
                TableCellTextField(
                    text: Binding(
                        get: { data.cellValue(row: row, column: column) },
                        set: { newValue in
                            var copy = data.normalized()
                            copy.setCellValue(newValue, row: row, column: column)
                            data = copy
                        }
                    ),
                    isHeader: isHeader,
                    isFocused: isFocused,
                    fontSize: cellFontSize,
                    onFocusChanged: { focused in
                        if focused {
                            focusedCell = coord
                        } else if focusedCell == coord {
                            focusedCell = nil
                        }
                    },
                    onTab: { reverse in
                        handleTab(from: coord, reverse: reverse)
                    },
                    onReturn: {
                        handleReturn(from: coord)
                    },
                    onArrowVertical: { delta in
                        handleVerticalArrow(from: coord, delta: delta)
                    }
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !isReadOnly {
                focusedCell = coord
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredRow = row
                hoveredColumn = column
            }
        }
        .overlay(
            Rectangle()
                .stroke(isFocused && !isReadOnly ? accentGold : Color.clear, lineWidth: 1.5)
        )
    }

    private func rowHandle(for row: Int) -> some View {
        let isActive = hoveredRow == row || focusedCell?.row == row
        return Menu {
            Button {
                var copy = data.normalized()
                copy.insertRow(at: row)
                data = copy
                focusedCell = TableCellCoordinate(row: row, column: 0)
            } label: {
                Label("Insert Row Above", systemImage: "arrow.up.to.line")
            }

            Button {
                var copy = data.normalized()
                copy.insertRow(at: row + 1)
                data = copy
                focusedCell = TableCellCoordinate(row: row + 1, column: 0)
            } label: {
                Label("Insert Row Below", systemImage: "arrow.down.to.line")
            }

            Button {
                var copy = data.normalized()
                copy.duplicateRow(at: row)
                data = copy
                focusedCell = TableCellCoordinate(row: row + 1, column: 0)
            } label: {
                Label("Duplicate Row", systemImage: "plus.square.on.square")
            }

            Divider()

            Button {
                var copy = data.normalized()
                if copy.moveRow(from: row, to: row - 1) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: row - 1, column: focusedCell?.column ?? 0)
                }
            } label: {
                Label("Move Row Up", systemImage: "arrow.up")
            }
            .disabled(row == 0)

            Button {
                var copy = data.normalized()
                if copy.moveRow(from: row, to: row + 1) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: row + 1, column: focusedCell?.column ?? 0)
                }
            } label: {
                Label("Move Row Down", systemImage: "arrow.down")
            }
            .disabled(row >= rowCount - 1)

            Divider()

            Button(role: .destructive) {
                var copy = data.normalized()
                if copy.deleteRow(at: row) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: min(row, copy.rowCount - 1), column: 0)
                }
            } label: {
                Label("Delete Row", systemImage: "trash")
            }
            .disabled(rowCount <= 1)
        } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isActive ? accentGold.opacity(0.28) : handleBackgroundColor)
                .frame(width: 18, height: 22)
                .overlay(
                    Image(systemName: "ellipsis")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(90))
                        .foregroundStyle(isActive ? accentGold : .secondary)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Row \(row + 1) Options")
    }

    private func columnHandle(for col: Int) -> some View {
        let isActive = hoveredColumn == col || focusedCell?.column == col
        return Menu {
            Button {
                var copy = data.normalized()
                copy.insertColumn(at: col)
                data = copy
                focusedCell = TableCellCoordinate(row: 0, column: col)
            } label: {
                Label("Insert Column Left", systemImage: "arrow.left.to.line")
            }

            Button {
                var copy = data.normalized()
                copy.insertColumn(at: col + 1)
                data = copy
                focusedCell = TableCellCoordinate(row: 0, column: col + 1)
            } label: {
                Label("Insert Column Right", systemImage: "arrow.right.to.line")
            }

            Divider()

            Button {
                var copy = data.normalized()
                if copy.moveColumn(from: col, to: col - 1) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: focusedCell?.row ?? 0, column: col - 1)
                }
            } label: {
                Label("Move Column Left", systemImage: "arrow.left")
            }
            .disabled(col == 0)

            Button {
                var copy = data.normalized()
                if copy.moveColumn(from: col, to: col + 1) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: focusedCell?.row ?? 0, column: col + 1)
                }
            } label: {
                Label("Move Column Right", systemImage: "arrow.right")
            }
            .disabled(col >= columnCount - 1)

            Divider()

            Button {
                var copy = data.normalized()
                copy.sortByColumn(col, ascending: true)
                data = copy
            } label: {
                Label("Sort Ascending (A→Z)", systemImage: "arrow.up.arrow.down")
            }

            Button {
                var copy = data.normalized()
                copy.sortByColumn(col, ascending: false)
                data = copy
            } label: {
                Label("Sort Descending (Z→A)", systemImage: "arrow.up.arrow.down")
            }

            Divider()

            Button(role: .destructive) {
                var copy = data.normalized()
                if copy.deleteColumn(at: col) {
                    data = copy
                    focusedCell = TableCellCoordinate(row: 0, column: min(col, copy.columnCount - 1))
                }
            } label: {
                Label("Delete Column", systemImage: "trash")
            }
            .disabled(columnCount <= 1)
        } label: {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isActive ? accentGold.opacity(0.28) : handleBackgroundColor)
                .frame(width: 26, height: 14)
                .overlay(
                    Image(systemName: "ellipsis")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isActive ? accentGold : .secondary)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .help("Column \(col + 1) Options")
    }

    // MARK: - Navigation & Mutations

    private func handleTab(from coord: TableCellCoordinate, reverse: Bool) {
        if let target = data.nextCell(after: coord, reverse: reverse) {
            focusedCell = target
        } else if !reverse && !isReadOnly {
            addRowAtEnd(focusFirstCell: true)
        }
    }

    private func handleReturn(from coord: TableCellCoordinate) {
        if coord.row + 1 < rowCount {
            focusedCell = TableCellCoordinate(row: coord.row + 1, column: coord.column)
        } else if !isReadOnly {
            var copy = data.normalized()
            copy.insertRow()
            data = copy
            focusedCell = TableCellCoordinate(row: copy.rowCount - 1, column: coord.column)
        }
    }

    private func handleVerticalArrow(from coord: TableCellCoordinate, delta: Int) {
        let nextRow = coord.row + delta
        guard nextRow >= 0, nextRow < rowCount else { return }
        focusedCell = TableCellCoordinate(row: nextRow, column: coord.column)
    }

    private func addRowAtEnd(focusFirstCell: Bool) {
        var copy = data.normalized()
        copy.insertRow()
        data = copy
        if focusFirstCell {
            focusedCell = TableCellCoordinate(row: copy.rowCount - 1, column: 0)
        }
    }

    private func addColumnAtEnd(focusTopCell: Bool) {
        var copy = data.normalized()
        copy.insertColumn()
        data = copy
        if focusTopCell {
            focusedCell = TableCellCoordinate(row: 0, column: copy.columnCount - 1)
        }
    }

    private func copyToPasteboard(_ content: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        feedbackTask?.cancel()
        withAnimation {
            feedbackMessage = label
        }
        let task = DispatchWorkItem {
            withAnimation {
                feedbackMessage = nil
            }
        }
        feedbackTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: task)
    }
}

// MARK: - AppKit-Backed Cell Field for Crisp Tab / Shift-Tab / Return Handling

private final class AutoGrowingTableNSTextField: NSTextField {
    override var intrinsicContentSize: NSSize {
        guard let cell = self.cell else {
            return super.intrinsicContentSize
        }
        let width = bounds.width > 20 ? bounds.width : 140
        let rect = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        let measured = cell.cellSize(forBounds: rect)
        return NSSize(width: NSView.noIntrinsicMetric, height: max(20, ceil(measured.height)))
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        invalidateIntrinsicContentSize()
    }
}

private struct TableCellTextField: NSViewRepresentable {
    @Binding var text: String
    let isHeader: Bool
    let isFocused: Bool
    let fontSize: CGFloat
    let onFocusChanged: (Bool) -> Void
    let onTab: (Bool) -> Void
    let onReturn: () -> Void
    let onArrowVertical: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> AutoGrowingTableNSTextField {
        let field = AutoGrowingTableNSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.font = NSFont.systemFont(ofSize: fontSize, weight: isHeader ? .semibold : .regular)
        field.textColor = .labelColor
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        return field
    }

    func updateNSView(_ nsView: AutoGrowingTableNSTextField, context: Context) {
        context.coordinator.parent = self

        let targetFont = NSFont.systemFont(ofSize: fontSize, weight: isHeader ? .semibold : .regular)
        if nsView.font != targetFont {
            nsView.font = targetFont
            nsView.invalidateIntrinsicContentSize()
        }

        if nsView.stringValue != text {
            nsView.stringValue = text
            nsView.invalidateIntrinsicContentSize()
        }

        if isFocused {
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                let editor = window.firstResponder as? NSTextView
                let alreadyFocused = (window.firstResponder === nsView) || (editor?.delegate as? NSTextField === nsView)
                if !alreadyFocused {
                    window.makeFirstResponder(nsView)
                    if let fieldEditor = nsView.currentEditor() {
                        let end = (nsView.stringValue as NSString).length
                        fieldEditor.selectedRange = NSRange(location: end, length: 0)
                    }
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TableCellTextField

        init(parent: TableCellTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChanged(true)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let newText = field.stringValue
            if parent.text != newText {
                parent.text = newText
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChanged(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                parent.onTab(false)
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                parent.onTab(true)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.option) {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onReturn()
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                let location = textView.selectedRange().location
                if location == 0 || !textView.string.contains("\n") {
                    parent.onArrowVertical(-1)
                    return true
                }
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                let end = (textView.string as NSString).length
                if textView.selectedRange().location >= end || !textView.string.contains("\n") {
                    parent.onArrowVertical(1)
                    return true
                }
            }
            return false
        }
    }
}
