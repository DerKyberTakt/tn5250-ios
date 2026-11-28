import Mobile
import SwiftUI
import UIKit

/// The text of a file as the Go core read it (see core/mobile/files.go).
struct FileText: Decodable {
    var text: String
    var ccsid: Int
    var truncated: Bool
    var binary: Bool
    var size: Int
    /// How the text lies in bytes; it goes back to the core with a save.
    var form: String
    /// The text gives the same bytes back, so the file can be changed and saved.
    var editable: Bool

    /// The bytes of the file on the host, as far as known (-1 when not).
    var bytes: Int {
        for part in form.split(separator: ";") where part.hasPrefix("size=") {
            return Int(part.dropFirst(5)) ?? size
        }
        return size
    }
}

/// The first sheet of an Excel workbook (see core/mobile/sheet.go).
struct SheetData: Decodable {
    let sheet: String
    let sheets: Int
    let rows: [[String]]
    let truncated: Bool

    var columnCount: Int { return rows.first?.count ?? 0 }

    func cell(_ r: Int, _ c: Int) -> String? {
        return r < rows.count && c < rows[r].count ? rows[r][c] : ""
    }
}

/// Delimited text as rows and cells (see core/mobile/table.go). The core splits the text
/// and puts it together again, so that nothing but a changed cell changes in the file.
struct TableData: Codable {
    var delimiter: String
    var rows: [[String]]
    var quoted: [String]
    var endsWithLine: Bool
    /// The core gives the very text back from these rows.
    var exact: Bool

    enum CodingKeys: String, CodingKey {
        case delimiter, rows, quoted, exact
        case endsWithLine = "final"
    }

    static func parse(_ text: String) -> TableData? {
        guard let data = MobileParseTable(text).data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(TableData.self, from: data)
    }

    /// The rows as text again; nil when that fails.
    func formatted() -> String? {
        guard let data = try? JSONEncoder().encode(self), let json = String(data: data, encoding: .utf8) else { return nil }
        let text = MobileFormatTable(json)
        // The core answers with nothing when it cannot read the rows.
        return text.isEmpty && !rows.isEmpty ? nil : text
    }

    var columnCount: Int {
        var widest = 0
        for row in rows where row.count > widest { widest = row.count }
        return widest
    }

    func cell(_ r: Int, _ c: Int) -> String? {
        return r < rows.count && c < rows[r].count ? rows[r][c] : ""
    }
}

/// Where the viewer gets a file from and where it saves it: the host, or samples for the
/// pictures of a test run. Each call answers on the main thread.
struct FileSource {
    /// The file as text: the text, or nil and what went wrong.
    var read: (@escaping (FileText?, String) -> Void) -> Void
    /// The file as an Excel workbook: its first sheet, or nil and what went wrong.
    var sheet: (@escaping (SheetData?, String) -> Void) -> Void
    /// Saves text in the form given: the new form, or nil and what went wrong.
    var write: (String, String, @escaping (String?, String) -> Void) -> Void
    /// The path of the file on the host: its source file tells the language of a member.
    var path = ""
}

/// A file of the host: its text with line numbers, as a grid when it is delimited text or an
/// Excel workbook, or as a dump of its bytes when it is not text. Source (RPG, CL, DDS, SQL,
/// C) is coloured the way SEU is on the 5250 screen. Text can be changed and saved back;
/// two fingers change the size of the type.
struct FileViewer: View {
    let name: String
    let source: FileSource
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @AppStorage("files.fontSize") private var fontSize = 13.0
    @State private var started = false
    @State private var loading = true
    @State private var failure = ""
    @State private var file: FileText?
    @State private var lines: [String] = []
    /// The colours of the lines of a source file; nil for any other text.
    @State private var colors: LineColors?
    @State private var longest = ""
    @State private var sheet: SheetData?
    @State private var sheetProblem = ""
    @State private var table: TableData?
    @State private var columns: [String] = []
    @State private var asGrid = false
    @State private var selection: GridCell?
    @State private var editing = false
    @State private var draft = ""
    @State private var dirty = false
    @State private var saving = false
    @State private var problem = ""
    @State private var confirmDiscard = false
    @State private var pinchBase = 0.0
    @State private var notice = ""

    /// Names that open as a grid at once. Any other text can be switched to the grid.
    private static let gridNames: Set<String> = ["csv", "tsv", "tab", "psv"]
    private static let workbookNames: Set<String> = ["xlsx", "xlsm"]

    private var ending: String {
        return (name as NSString).pathExtension.lowercased()
    }

    /// The language the file is coloured as; "" for a file that is not source.
    private var language: String {
        return SourceColors.language(of: source.path.isEmpty ? name : source.path)
    }

    /// Text that can be shown as text or as a grid.
    private var isText: Bool {
        guard let file = file else { return false }
        return sheet == nil && !file.binary
    }

    private var canEdit: Bool {
        return isText && (file?.editable ?? false)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !loading && !note.isEmpty {
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundColor(Color(white: 0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.17))
                }
                content
                if !loading && failure.isEmpty {
                    footer
                }
            }
            .background(AppColors.page.ignoresSafeArea())
            .navigationTitle(Text(verbatim: name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editing ? "Cancel" : "Done") {
                        if !editing {
                            dismiss()
                        } else if dirty {
                            confirmDiscard = true
                        } else {
                            stopEditing()
                        }
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if saving {
                        ProgressView()
                    } else if editing {
                        Button("Save") { save() }
                            .disabled(!dirty)
                    } else if !loading && failure.isEmpty {
                        Button {
                            copyAll()
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .accessibilityLabel("Copy all")
                        if canEdit {
                            Button("Edit") { startEditing() }
                        }
                    }
                }
            }
            .onAppear(perform: load)
            .alert("Not saved", isPresented: problemShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(verbatim: problem)
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { stopEditing() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(dirty)
    }

    private var problemShown: Binding<Bool> {
        return Binding(get: { !problem.isEmpty }, set: { shown in if !shown { problem = "" } })
    }

    // MARK: what is shown

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !failure.isEmpty {
            Text(verbatim: failure)
                .foregroundColor(.red)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if let sheet = sheet {
            VStack(spacing: 0) {
                if let at = selection { cellBar(at) }
                DataGrid(columns: columns, rowCount: sheet.rows.count, cell: sheet.cell,
                         selection: $selection, fontSize: $fontSize)
            }
        } else if asGrid, let table = table {
            VStack(spacing: 0) {
                if let at = selection { cellBar(at) }
                DataGrid(columns: columns, rowCount: table.rows.count, cell: table.cell,
                         selection: $selection, fontSize: $fontSize)
            }
        } else if editing {
            CodeEditor(text: draftBinding, language: language, fontSize: CGFloat(fontSize))
                .simultaneousGesture(pinch)
        } else if lines.isEmpty {
            Text("This file is empty.")
                .foregroundColor(.secondary)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            textLines
        }
    }

    /// The lines of the file from the top left corner, as wide and as high as the screen
    /// lets them be; a long line scrolls sideways instead of folding.
    private var textLines: some View {
        let numbered = !(file?.binary ?? false)
        let colors = self.colors
        let font = UIFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let digit = ("0" as NSString).size(withAttributes: attributes).width
        let gutter = numbered ? CGFloat(max(String(lines.count).count, 2)) * digit : 0
        let widest = (longest as NSString).size(withAttributes: attributes).width + gutter + 40
        return GeometryReader { geo in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 12) {
                            if numbered {
                                Text(verbatim: String(index + 1))
                                    .lineLimit(1)
                                    .foregroundColor(Color(white: 0.42))
                                    .frame(width: gutter, alignment: .trailing)
                            }
                            lineText(index, colors: colors)
                                .lineLimit(1)
                                .fixedSize()
                                .textSelection(.enabled)
                        }
                        .frame(width: max(widest, geo.size.width - 24), alignment: .leading)
                    }
                }
                .font(.system(size: CGFloat(fontSize), design: .monospaced))
                .padding(12)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
            }
        }
        .simultaneousGesture(pinch)
    }

    /// One line, in the colours of its language when the file is source.
    private func lineText(_ index: Int, colors: LineColors?) -> Text {
        let line = lines[index]
        if line.isEmpty { return Text(verbatim: " ") }
        if let colors = colors { return Text(colors.text(line, at: index)) }
        return Text(verbatim: line)
    }

    private var pinch: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                if pinchBase == 0 { pinchBase = fontSize }
                fontSize = TextZoom.size(base: pinchBase, scale: scale)
            }
            .onEnded { _ in pinchBase = 0 }
    }

    /// The cell that is picked: where it is and all of its text. While the file is being
    /// changed, the text of the cell is typed here.
    private func cellBar(_ at: GridCell) -> some View {
        let label = GridText.letters(at.col) + String(at.row + 1)
        let value = cellValue(at)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: label)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(AppColors.accent)
            if editing && canChange(at) {
                TextField("Cell", text: cellBinding(at))
                    .font(.system(size: 15, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
            } else {
                Text(verbatim: value)
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    UIPasteboard.general.string = value
                    notice = "Copied " + label
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("Copy the cell")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(white: 0.16))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if isText {
                Picker("View", selection: gridBinding) {
                    Text("Text").tag(false)
                    Text("Grid").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
            }
            Text(verbatim: notice.isEmpty ? info : notice)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                fontSize = TextZoom.step(fontSize, by: -1)
            } label: {
                Image(systemName: "textformat.size.smaller")
                    .frame(width: 34, height: 30)
            }
            .accessibilityLabel("Smaller type")
            Button {
                fontSize = TextZoom.step(fontSize, by: 1)
            } label: {
                Image(systemName: "textformat.size.larger")
                    .frame(width: 34, height: 30)
            }
            .accessibilityLabel("Larger type")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(AppColors.bar)
    }

    /// One line about the file for the bottom of the page.
    private var info: String {
        if let sheet = sheet {
            return sheet.rows.count == 1 ? "1 row" : "\(sheet.rows.count) rows"
        }
        guard let file = file else { return "" }
        var parts: [String] = []
        if !file.binary { parts.append("CCSID \(file.ccsid)") }
        if file.bytes >= 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file))
        }
        if asGrid, let table = table {
            parts.append(table.rows.count == 1 ? "1 row" : "\(table.rows.count) rows")
        } else if !file.binary {
            parts.append(lines.count == 1 ? "1 line" : "\(lines.count) lines")
        }
        return parts.joined(separator: "  -  ")
    }

    /// What the reader has to know about this file before anything else: why it shows as
    /// a dump, or why it cannot be changed.
    private var note: String {
        if let sheet = sheet {
            var text = "Excel workbook, sheet \"" + sheet.sheet + "\""
            if sheet.sheets > 1 { text += " (the first of \(sheet.sheets))" }
            text += ". It is shown here, not changed."
            if sheet.truncated { text += " Only the first 10,000 rows and 256 columns are shown." }
            return text
        }
        guard let file = file else { return "" }
        if file.binary {
            var text = sheetProblem.isEmpty ? "" : "The workbook could not be read (" + sheetProblem + "). "
            text += "This file is not text. " + (file.truncated ? "Its first bytes" : "Its bytes")
            text += " are shown as a dump: where they are, the bytes in hex, and the same bytes as characters."
            text += " Use Download in the list to get the file onto this device."
            return text
        }
        if file.truncated {
            return "Only the first part of this file is shown. A file this large cannot be changed here."
        }
        if !file.editable {
            return "This file opens read-only: it has bytes or line ends that would not stay the same if it were saved from here."
        }
        if editing && asGrid, let table = table, !table.exact {
            return "The grid cannot keep the layout of this file exactly. Switch to Text to change it."
        }
        return ""
    }

    // MARK: reading

    private func load() {
        if started { return }
        started = true
        if FileViewer.workbookNames.contains(ending) {
            source.sheet { data, why in
                if let data = data {
                    columns = (0..<data.columnCount).map { GridText.letters($0) }
                    sheet = data
                    loading = false
                } else {
                    // Not a workbook after all: show what it is.
                    sheetProblem = why
                    loadText()
                }
            }
        } else {
            loadText()
        }
    }

    private func loadText() {
        source.read { text, why in
            file = text
            if let text = text {
                failure = ""
                setLines(text.text)
                if !text.binary && FileViewer.gridNames.contains(ending) {
                    showGrid(of: text.text)
                }
            } else {
                failure = why.isEmpty ? "The file could not be read." : why
            }
            loading = false
        }
    }

    /// Splits text into the lines to show. A tab becomes blanks up to the next eighth
    /// column, so the lines measure the way they are drawn.
    private func setLines(_ text: String) {
        var out = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).map { line -> String in
            if !line.contains("\t") { return String(line) }
            var wide = ""
            var column = 0
            for character in line {
                if character == "\t" {
                    let blanks = 8 - column % 8
                    wide += String(repeating: " ", count: blanks)
                    column += blanks
                } else {
                    wide.append(character)
                    column += 1
                }
            }
            return wide
        }
        if out.last == "" { out.removeLast() }
        var widest = ""
        for line in out where line.utf16.count > widest.utf16.count { widest = line }
        lines = out
        longest = widest
        colors = nil
        // The colours come a moment later: a long source takes the core a while.
        let language = self.language
        if language.isEmpty || (file?.binary ?? false) { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let made = LineColors(lines: out, language: language)
            DispatchQueue.main.async {
                if lines.count == out.count { colors = made }
            }
        }
    }

    private func showGrid(of text: String) {
        guard let parsed = TableData.parse(text) else {
            notice = "This text could not be split into cells."
            return
        }
        columns = (0..<parsed.columnCount).map { GridText.letters($0) }
        table = parsed
        selection = nil
        asGrid = true
    }

    private var gridBinding: Binding<Bool> {
        return Binding(get: { asGrid }, set: { on in
            if on == asGrid { return }
            notice = ""
            if on {
                showGrid(of: editing ? draft : (file?.text ?? ""))
            } else {
                // Cells changed in the grid go into the text.
                if editing, let table = table, table.exact, let text = table.formatted() {
                    draft = text
                }
                selection = nil
                asGrid = false
            }
        })
    }

    // MARK: cells

    private func cellValue(_ at: GridCell) -> String {
        if let sheet = sheet { return sheet.cell(at.row, at.col) ?? "" }
        return table?.cell(at.row, at.col) ?? ""
    }

    /// A cell can be changed when the grid keeps the file exactly and the row has the cell
    /// (a short row is not made longer here).
    private func canChange(_ at: GridCell) -> Bool {
        guard sheet == nil, let table = table, table.exact else { return false }
        return at.row < table.rows.count && at.col < table.rows[at.row].count
    }

    private func cellBinding(_ at: GridCell) -> Binding<String> {
        return Binding(get: { cellValue(at) }, set: { value in
            guard canChange(at), table?.rows[at.row][at.col] != value else { return }
            table?.rows[at.row][at.col] = value
            dirty = true
        })
    }

    // MARK: changing

    private var draftBinding: Binding<String> {
        return Binding(get: { draft }, set: { value in
            if value != draft {
                draft = value
                dirty = true
            }
        })
    }

    private func startEditing() {
        guard let file = file, canEdit else { return }
        draft = file.text
        dirty = false
        notice = ""
        editing = true
    }

    /// Leaves the changes behind and shows the file as it was read.
    private func stopEditing() {
        editing = false
        dirty = false
        draft = ""
        if asGrid, let file = file {
            showGrid(of: file.text)
        }
    }

    private func save() {
        guard let file = file, editing, !saving else { return }
        var text = draft
        if asGrid, let table = table, table.exact {
            guard let formatted = table.formatted() else {
                problem = "The cells could not be put back into text. Nothing was saved."
                return
            }
            text = formatted
        }
        saving = true
        source.write(text, file.form) { form, why in
            saving = false
            guard let form = form else {
                problem = why.isEmpty ? "The file could not be saved." : why
                return
            }
            self.file?.text = text
            self.file?.form = form
            setLines(text)
            editing = false
            dirty = false
            draft = ""
            notice = "Saved"
            onSaved()
        }
    }

    private func copyAll() {
        if let sheet = sheet {
            UIPasteboard.general.string = GridText.tabbed(columns: nil, columnCount: sheet.columnCount,
                                                          rowCount: sheet.rows.count, cell: sheet.cell)
        } else if let file = file {
            UIPasteboard.general.string = file.text
        }
        notice = "Copied"
    }
}

// MARK: - samples for the pictures of a test run

extension FileSource {
    /// A file that is not on any host: "text", "grid" or "dump" (see RootView's test hooks).
    static func sample(_ kind: String) -> FileSource {
        let text: String
        var binary = false
        switch kind {
        case "grid":
            let rows = (1...40).map { n -> String in
                let day = String(format: "%02d", n % 28 + 1)
                return "\(100200 + n),\"Sample Customer \(n % 7 + 1), Inc.\",ITEM-\(n * 37 % 900 + 100),\(n % 12 + 1),\(n * 3 % 40 + 5).50,2026-12-" + day
            }
            text = "ORDER,CUSTOMER,ITEM,QTY,PRICE,SHIP DATE\n" + rows.joined(separator: "\n") + "\n"
        case "dump":
            binary = true
            text = [
                "00000000  21 3C 61 72 63 68 3E 0A  6D 61 69 6E 2E 6F 2F 20  !<arch>.main.o/ ",
                "00000010  20 20 20 20 20 20 20 20  31 37 36 34 32 38 38 30          17642880",
                "00000020  30 30 20 20 30 20 20 20  20 20 30 20 20 20 20 20  00  0     0     ",
                "00000030  31 30 30 36 34 34 20 20  31 32 34 38 20 20 20 20  100644  1248    ",
                "00000040  20 20 60 0A 01 DF 00 03  00 00 00 00 00 00 03 5C    `............\\",
                "00000050  00 00 00 2B 00 00 00 00  2E 74 65 78 74 00 00 00  ...+.....text...",
            ].joined(separator: "\n") + "\n"
        case "cl":
            text = "/* Nightly: saves the order file and tells the operator */\nPGM PARM(&LIB)\n  DCL VAR(&LIB) TYPE(*CHAR) LEN(10)\n  DCL VAR(&COUNT) TYPE(*DEC) LEN(10 0)\n  RTVMBRD FILE(&LIB/ORDERS) NBRCURRCD(&COUNT)\n  IF COND(&COUNT *GT 0) THEN(DO)\n    SAVOBJ OBJ(ORDERS) LIB(&LIB) DEV(*SAVF) SAVF(QGPL/ORDSAVF)\n    MONMSG MSGID(CPF0000) EXEC(GOTO CMDLBL(FAILED))\n  ENDDO\n  SNDPGMMSG MSG('Orders saved') TOPGMQ(*EXT)\n  RETURN\nFAILED:\n  SNDPGMMSG MSGID(CPF9898) MSGF(QCPFMSG) MSGDTA('The save failed') MSGTYPE(*ESCAPE)\nENDPGM\n"
        default:
            text = "**free\n// Orders that wait for a shipping date\nctl-opt dftactgrp(*no) actgrp(*new);\n\ndcl-f ORDERS keyed usage(*input);\ndcl-s count int(10);\n\nsetll *loval ORDERS;\nread ORDERS;\ndow not %eof(ORDERS);\n\tif SHIPDATE = *loval;\n\t\tcount += 1;\n\tendif;\n\tread ORDERS;\nenddo;\n\ndsply ('Orders without a date: ' + %char(count));\n*inlr = *on;\nreturn;\n"
        }
        let size = text.utf8.count
        let file = FileText(text: text, ccsid: binary ? 0 : 1208, truncated: binary, binary: binary, size: binary ? 48213 : size,
                            form: binary ? "" : "ccsid=1208;bom=0;crlf=0;nl=0;size=\(size);mod=0", editable: !binary)
        return FileSource(
            read: { done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done(file, "") } },
            sheet: { done in DispatchQueue.main.async { done(nil, "samples have no workbook") } },
            write: { _, form, done in DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done(form, "") } })
    }
}
