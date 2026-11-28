import SwiftUI
import UIKit

/// One cell of a grid: its row and column, both counted from 0.
struct GridCell: Equatable {
    var row: Int
    var col: Int
}

/// The size of the type in a grid or a text, changed with two fingers.
enum TextZoom {
    static let range: ClosedRange<Double> = 8...34

    /// The size after a pinch that started at base. Half points, so a slow pinch does not
    /// lay the page out again for every hair's breadth.
    static func size(base: Double, scale: CGFloat) -> Double {
        let size = base * Double(scale)
        return min(max((size * 2).rounded() / 2, range.lowerBound), range.upperBound)
    }

    static func step(_ size: Double, by delta: Double) -> Double {
        return min(max(size + delta, range.lowerBound), range.upperBound)
    }
}

/// Rows and columns in a fixed-width type. It scrolls both ways, the column names stay on
/// top, a tap picks a cell, and two fingers change the size of the type.
struct DataGrid: View {
    let columns: [String]
    let rowCount: Int
    /// The text of a cell; nil is a NULL of the database.
    let cell: (Int, Int) -> String?
    @Binding var selection: GridCell?
    @Binding var fontSize: Double
    /// Hears where the top of the rows is: 0 at rest, negative when they are pushed up.
    var onScroll: ((CGFloat) -> Void)?
    @State private var pinchBase: Double = 0

    private var charWidth: CGFloat { return CGFloat(fontSize) * 0.61 }

    /// The width of each column in points: the widest of its name and the first rows.
    private var widths: [CGFloat] {
        var lengths = columns.map { $0.count }
        for r in 0..<min(rowCount, 200) {
            for c in lengths.indices {
                if let value = cell(r, c) { lengths[c] = max(lengths[c], value.count) }
            }
        }
        return lengths.map { CGFloat(min(max($0, 3), 44)) * charWidth + 16 }
    }

    var body: some View {
        let widths = self.widths
        let gutter = CGFloat(max(String(rowCount).count, 2)) * charWidth + 8
        let font = Font.system(size: CGFloat(fontSize), design: .monospaced)
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(0..<rowCount, id: \.self) { r in
                            row(r, widths: widths, gutter: gutter)
                                .font(font)
                        }
                    } header: {
                        header(widths: widths, gutter: gutter)
                            .font(font.weight(.semibold))
                    }
                }
                // Smaller than the view, the grid still starts in the top left corner.
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                .background(
                    GeometryReader { inner in
                        Color.clear.preference(key: GridTopKey.self, value: inner.frame(in: .named("datagrid")).minY)
                    }
                )
            }
            .coordinateSpace(name: "datagrid")
            .onPreferenceChange(GridTopKey.self) { top in
                onScroll?(top)
            }
        }
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    if pinchBase == 0 { pinchBase = fontSize }
                    fontSize = TextZoom.size(base: pinchBase, scale: scale)
                }
                .onEnded { _ in pinchBase = 0 }
        )
    }

    private func header(widths: [CGFloat], gutter: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: "")
                .frame(width: gutter + 8, alignment: .trailing)
            ForEach(columns.indices, id: \.self) { c in
                Text(verbatim: columns[c])
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(width: widths[c], alignment: .leading)
                    .foregroundColor(selection?.col == c ? AppColors.accent : .primary)
            }
        }
        .padding(.vertical, 5)
        .background(Color(white: 0.22))
    }

    private func row(_ r: Int, widths: [CGFloat], gutter: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: String(r + 1))
                .lineLimit(1)
                .foregroundColor(Color(white: 0.5))
                .frame(width: gutter, alignment: .trailing)
                .padding(.trailing, 8)
            ForEach(columns.indices, id: \.self) { c in
                let value = cell(r, c)
                let chosen = selection?.row == r && selection?.col == c
                Text(verbatim: value ?? "-")
                    .foregroundColor(value == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(width: widths[c], alignment: .leading)
                    .padding(.vertical, 3)
                    .background(chosen ? AppColors.accent.opacity(0.4) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection = chosen ? nil : GridCell(row: r, col: c)
                    }
            }
        }
        .background(selection?.row == r ? Color(white: 0.25) : (r % 2 == 1 ? Color(white: 0.17) : Color(white: 0.12)))
    }
}

/// Where the top of the rows of a grid is inside its scroll view.
private struct GridTopKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// The cells of a grid as text for the clipboard and for a file.
enum GridText {
    /// The name of a column the way a spreadsheet counts: A to Z, then AA, AB and on.
    static func letters(_ index: Int) -> String {
        var n = index + 1
        var out = ""
        while n > 0 {
            let rest = (n - 1) % 26
            out = String(UnicodeScalar(UInt8(65 + rest))) + out
            n = (n - 1) / 26
        }
        return out
    }

    /// A cell on one line: a tab or a line end inside it would break the columns of a paste.
    private static func flat(_ text: String) -> String {
        return text.replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    /// One row, its cells set apart by tabs: a spreadsheet pastes that as cells.
    static func row(_ r: Int, columnCount: Int, cell: (Int, Int) -> String?) -> String {
        return (0..<columnCount).map { flat(cell(r, $0) ?? "") }.joined(separator: "\t")
    }

    /// One column from top to bottom, a line for each row.
    static func column(_ c: Int, name: String?, rowCount: Int, cell: (Int, Int) -> String?) -> String {
        var lines: [String] = []
        if let name = name { lines.append(flat(name)) }
        for r in 0..<rowCount { lines.append(flat(cell(r, c) ?? "")) }
        return lines.joined(separator: "\n")
    }

    /// Every row, cells set apart by tabs. The column names come first when given.
    static func tabbed(columns: [String]?, columnCount: Int, rowCount: Int, cell: (Int, Int) -> String?) -> String {
        var lines: [String] = []
        if let columns = columns { lines.append(columns.map(flat).joined(separator: "\t")) }
        for r in 0..<rowCount { lines.append(row(r, columnCount: columnCount, cell: cell)) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every row as CSV (RFC 4180), the column names first.
    static func csv(columns: [String], rowCount: Int, cell: (Int, Int) -> String?) -> String {
        func quote(_ text: String) -> String {
            if text.contains(",") || text.contains("\"") || text.contains("\n") || text.contains("\r") {
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return text
        }
        var lines = [columns.map(quote).joined(separator: ",")]
        for r in 0..<rowCount {
            lines.append(columns.indices.map { quote(cell(r, $0) ?? "") }.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Writes text to a file of its own in the temporary folder, for the share sheet
    /// (Save to Files, AirDrop, Mail). Nil when it cannot be written.
    static func file(named name: String, text: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
