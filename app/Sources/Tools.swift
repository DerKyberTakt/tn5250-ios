import Mobile
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The tools that talk to the host servers of a connection (not through the 5250 screen).
enum ToolKind: String {
    case sql, files

    var title: String {
        switch self {
        case .sql: return "Run SQL Scripts"
        case .files: return "Files (IFS)"
        }
    }

    var icon: String {
        switch self {
        case .sql: return "tablecells"
        case .files: return "folder"
        }
    }
}

/// A tool to open, with the sign-on it uses. The password lives only as long as the tool.
struct ToolTarget: Identifiable {
    let id = UUID()
    let kind: ToolKind
    let profile: ConnectionProfile
    let user: String
    let password: String
    /// Pictures of a test run: the tool shows this sample and talks to no host.
    var sample = ""
}

/// A tool that still needs a user and a password (the connection has none saved).
struct ToolRequest: Identifiable {
    let id = UUID()
    let kind: ToolKind
    let profile: ConnectionProfile
}

/// Asks for the sign-on of a tool. Nothing typed here is saved.
struct ToolSignOnSheet: View {
    let request: ToolRequest
    let open: (ToolTarget) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var user: String
    @State private var password = ""

    init(request: ToolRequest, open: @escaping (ToolTarget) -> Void) {
        self.request = request
        self.open = open
        _user = State(initialValue: request.profile.user)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("User") {
                        TextField("user profile", text: $user)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Password") {
                        SecureField("password", text: $password)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text(verbatim: request.profile.title)
                } footer: {
                    Text("This tool signs on to the host servers of the system. The password is used for this tool only and is not saved. One wrong password counts as a failed sign-on on the system.")
                }
            }
            .navigationTitle(request.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign on") {
                        let target = ToolTarget(kind: request.kind, profile: request.profile,
                                                user: user.trimmingCharacters(in: .whitespaces), password: password)
                        dismiss()
                        open(target)
                    }
                    .disabled(user.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                }
            }
        }
    }
}

/// The tool of a target, full screen.
struct ToolHost: View {
    let target: ToolTarget

    var body: some View {
        switch target.kind {
        case .sql:
            ScriptView(target: target)
        case .files:
            if target.sample.isEmpty {
                FilesView(target: target)
            } else {
                FileViewer(name: target.sample == "grid" ? "orders.csv" : (target.sample == "dump" ? "libmain.a" : "ORDCHK.rpgle"),
                           source: FileSource.sample(target.sample))
            }
        }
    }
}

// MARK: - Run SQL Scripts

/// What one statement produced (the JSON of the Go core, see core/mobile/script.go).
struct ScriptResult: Identifiable {
    let id = UUID()
    var number = 0
    var statement: String
    var kind = "none"
    var columns: [String] = []
    var rows: [[String?]] = []
    var more = false
    var updateCount = 0
    var messages: [String] = []
    var elapsedMs = 0

    private struct Wire: Decodable {
        let kind: String
        let columns: [String]
        let rows: [[String?]]
        let more: Bool
        let updateCount: Int
        let messages: [String]
        let elapsedMs: Int
    }

    /// Takes the answer of a run, or adds the rows of a fetch.
    mutating func apply(_ json: String, append: Bool) {
        guard let data = json.data(using: .utf8), let wire = try? JSONDecoder().decode(Wire.self, from: data) else {
            kind = "error"
            messages = ["The answer of the host could not be read."]
            more = false
            return
        }
        if append {
            if wire.kind == "rows" { rows += wire.rows }
            messages += wire.messages
        } else {
            kind = wire.kind
            columns = wire.columns
            rows = wire.rows
            updateCount = wire.updateCount
            messages = wire.messages
            elapsedMs = wire.elapsedMs
        }
        more = wire.more
    }

    var summary: String {
        let time = "  (\(elapsedMs) ms)"
        switch kind {
        case "rows":
            return (rows.count == 1 ? "1 row" : "\(rows.count) rows") + (more ? ", more available" : "") + time
        case "count":
            return (updateCount == 1 ? "1 row affected" : "\(updateCount) rows affected") + time
        case "error":
            return "Failed"
        default:
            return "Done" + time
        }
    }

    /// The start of the statement, for its tab.
    var tabLabel: String {
        let flat = statement.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > 18 ? String(flat.prefix(18)) + "..." : flat
    }

    /// The statement gave rows to show in a grid.
    var hasGrid: Bool {
        return kind == "rows" && !columns.isEmpty
    }

    /// The text of a cell; nil is a NULL.
    func cell(_ r: Int, _ c: Int) -> String? {
        return r < rows.count && c < rows[r].count ? rows[r][c] : ""
    }
}

/// One statement of the script, as the Go core splits it.
struct ScriptStatement: Decodable, Identifiable {
    let text: String
    let kind: String
    let line: Int

    var id: Int { return line }

    var label: String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 60 ? String(flat.prefix(60)) + "..." : flat
    }
}

/// A script and its results for one connection. The calls into the core block, so they run
/// on a queue of their own; published values change on the main thread.
final class ScriptModel: ObservableObject {
    @Published var text: String {
        didSet { UserDefaults.standard.set(text, forKey: key) }
    }
    /// One result for each statement that ran, the oldest first: the tabs under the script.
    @Published var results: [ScriptResult] = []
    /// The result whose tab is open.
    @Published var selected: UUID?
    @Published var running = false
    @Published var status = "Ready"

    let title: String
    private let script: MobileScript?
    private let key: String
    private let queue = DispatchQueue(label: "tn5250.script")
    private var counter = 0
    /// Older results go when there are more than this many.
    private static let keep = 30
    /// The line earlier versions put on top of a new script; it is a hint now, not text.
    private static let oldHint = "-- SQL, CL: commands and QSH: lines. End a statement with ;\n"
    private static let oldSample = "SELECT CURRENT SERVER, CURRENT USER, CURRENT TIMESTAMP FROM SYSIBM.SYSDUMMY1;\n"

    init(target: ToolTarget) {
        let p = target.profile
        title = p.title
        let storeKey = "script." + p.id.uuidString
        key = storeKey
        if !target.sample.isEmpty {
            // Pictures of a test run: a script and results that come from no host.
            script = nil
            text = "SELECT ORDNO, CUSTOMER, ITEM, QTY, PRICE FROM SALES.ORDERS\n  WHERE SHIPDATE IS NULL ORDER BY ORDNO;\nCL: CHKOBJ OBJ(SALES/ORDERS) OBJTYPE(*FILE);\n"
            results = ScriptModel.sampleResults()
            counter = results.count
            selected = results.first?.id
            status = "Ready  -  job 123456/QUSER/QZRCSRVS"
            return
        }
        var saved = UserDefaults.standard.string(forKey: storeKey) ?? ""
        if saved.hasPrefix(ScriptModel.oldHint) {
            saved = String(saved.dropFirst(ScriptModel.oldHint.count))
            if saved == ScriptModel.oldSample { saved = "" }
        }
        text = saved
        script = MobileNewScript(p.host, 0, p.tls, p.trustAnyCertificate, target.user, target.password)
    }

    private static func sampleResults() -> [ScriptResult] {
        var rows = ScriptResult(statement: "SELECT ORDNO, CUSTOMER, ITEM, QTY, PRICE FROM SALES.ORDERS\n  WHERE SHIPDATE IS NULL ORDER BY ORDNO")
        rows.number = 1
        rows.kind = "rows"
        rows.columns = ["ORDNO", "CUSTOMER", "ITEM", "QTY", "PRICE", "SHIPDATE"]
        rows.rows = (1...60).map { n -> [String?] in
            ["\(100200 + n)", "Sample Customer \(n % 7 + 1), Inc.", "ITEM-\(n * 37 % 900 + 100)", "\(n % 12 + 1)",
             "\(n * 3 % 40 + 5).50", nil]
        }
        rows.more = true
        rows.elapsedMs = 38
        var command = ScriptResult(statement: "CL: CHKOBJ OBJ(SALES/ORDERS) OBJTYPE(*FILE)")
        command.number = 2
        command.elapsedMs = 12
        var failed = ScriptResult(statement: "SELECT * FROM SALES.ORDRES")
        failed.number = 3
        failed.kind = "error"
        failed.messages = ["SQL0204  ORDRES in SALES type *FILE not found."]
        return [rows, command, failed]
    }

    /// The result of the open tab.
    var current: ScriptResult? {
        return results.first(where: { $0.id == selected }) ?? results.last
    }

    /// The statements of the script as it is now.
    var statements: [ScriptStatement] {
        guard let script = script, let data = script.statements(text).data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ScriptStatement].self, from: data)) ?? []
    }

    /// Puts an example at the end of the script, on a line of its own.
    func insert(_ example: String) {
        var next = text
        if !next.isEmpty && !next.hasSuffix("\n") { next += "\n" }
        text = next + example + "\n"
    }

    /// Runs statements in order and stops at the first one the host refuses.
    func run(_ list: [ScriptStatement]) {
        guard !running, let script = script, !list.isEmpty else { return }
        running = true
        status = list.count == 1 ? "Running..." : "Running \(list.count) statements..."
        // The core keeps one query open: older results cannot fetch more rows any longer.
        for index in results.indices { results[index].more = false }
        queue.async {
            var failed = false
            var done = 0
            for statement in list {
                var result = ScriptResult(statement: statement.text)
                do {
                    // A call that returns text hands its error back through a pointer.
                    var problem: NSError?
                    let json = script.run(statement.text, block: 200, error: &problem)
                    if let problem = problem { throw problem }
                    result.apply(json, append: false)
                } catch {
                    result.kind = "error"
                    result.messages = [error.localizedDescription]
                }
                failed = result.kind == "error"
                done += 1
                DispatchQueue.main.sync {
                    self.counter += 1
                    result.number = self.counter
                    for index in self.results.indices { self.results[index].more = false }
                    self.results.append(result)
                    if self.results.count > ScriptModel.keep {
                        self.results.removeFirst(self.results.count - ScriptModel.keep)
                    }
                    // The tab of the newest result opens: the last one, or the one that failed.
                    self.selected = result.id
                }
                if failed { break }
            }
            let job = script.job()
            DispatchQueue.main.async {
                self.running = false
                if failed {
                    self.status = done < list.count ? "Stopped at a failed statement (\(done) of \(list.count))" : "Failed"
                } else {
                    self.status = job.isEmpty ? "Ready" : "Ready  -  job " + job
                }
            }
        }
    }

    /// Brings the next rows of the newest query.
    func fetchMore(_ id: UUID) {
        guard !running, let script = script, results.contains(where: { $0.id == id && $0.more }) else { return }
        running = true
        status = "Fetching..."
        queue.async {
            var json = ""
            var failure = ""
            do {
                var problem: NSError?
                json = script.fetch(200, error: &problem)
                if let problem = problem { throw problem }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.running = false
                self.status = "Ready"
                guard let index = self.results.firstIndex(where: { $0.id == id }) else { return }
                if failure.isEmpty {
                    self.results[index].apply(json, append: true)
                } else {
                    self.results[index].more = false
                    self.results[index].messages.append(failure)
                }
            }
        }
    }

    /// Closes the tab of one result; the tab beside it opens.
    func close(_ id: UUID) {
        guard let index = results.firstIndex(where: { $0.id == id }) else { return }
        results.remove(at: index)
        if selected == id {
            selected = results.isEmpty ? nil : results[min(index, results.count - 1)].id
        }
    }

    func clear() {
        results = []
        selected = nil
    }

    /// Asks the host to stop the running SQL statement.
    func stop() {
        script?.cancel()
    }

    func close() {
        script?.close()
    }
}

struct ScriptView: View {
    @StateObject private var model: ScriptModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("grid.fontSize") private var gridSize = 13.0
    @State private var showExamples = false

    init(target: ToolTarget) {
        _model = StateObject(wrappedValue: ScriptModel(target: target))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    editor
                        .frame(height: min(max(geo.size.height * 0.3, 96), 260))
                    controls
                    if model.results.isEmpty {
                        Text("Results appear here, a tab for each statement.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(20)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    } else {
                        tabs
                        if let result = model.current {
                            ResultPane(result: result, running: model.running, fontSize: $gridSize,
                                       note: { model.status = $0 }, more: { model.fetchMore(result.id) })
                                .id(result.id)
                        }
                    }
                    Text(verbatim: model.status)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(AppColors.bar)
                }
            }
            .background(AppColors.page.ignoresSafeArea())
            .navigationTitle(Text(verbatim: "SQL  -  " + model.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        model.close()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showExamples = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("Examples")
                    .popover(isPresented: $showExamples) {
                        ScriptExamples { example in
                            model.insert(example)
                            showExamples = false
                        }
                    }
                }
            }
        }
    }

    /// The script. An empty one shows a hint in grey that is not part of the text.
    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $model.text)
                .font(.system(size: 15, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .background(Color(white: 0.10))
            if model.text.isEmpty {
                Text("SQL, CL: and QSH: statements, each ended with a semicolon. The i on top has examples.")
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundColor(Color(white: 0.42))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            // One key runs the script and, while it runs, stops it: the row keeps its width.
            if model.running {
                Button(role: .destructive) {
                    model.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .fixedSize()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button {
                    model.run(model.statements)
                } label: {
                    Label("Run all", systemImage: "play.fill")
                        .fixedSize()
                }
                .buttonStyle(.borderedProminent)
            }
            Menu {
                ForEach(model.statements) { statement in
                    Button(statement.label) { model.run([statement]) }
                }
            } label: {
                Label("Run one", systemImage: "play")
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            .disabled(model.running)
            if model.running {
                ProgressView()
            }
            Spacer(minLength: 0)
            Button("Clear") { model.clear() }
                .fixedSize()
                .disabled(model.results.isEmpty || model.running)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppColors.bar)
    }

    /// A tab for each result; the newest one comes into view.
    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.results) { result in
                        ResultTab(result: result, selected: result.id == model.current?.id,
                                  select: { model.selected = result.id }, close: { model.close(result.id) })
                            .id(result.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .background(Color(white: 0.05))
            .onChange(of: model.selected) { id in
                if let id = id {
                    withAnimation { proxy.scrollTo(id, anchor: .trailing) }
                }
            }
        }
    }
}

/// The tab of one result: its number, the start of its statement, and a key to close it.
struct ResultTab: View {
    let result: ScriptResult
    let selected: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "\(result.number)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(result.kind == "error" ? Color.red.opacity(0.75) : Color(white: selected ? 0.5 : 0.3))
                .cornerRadius(4)
            Text(verbatim: result.tabLabel)
                .font(.system(size: 13, weight: selected ? .semibold : .regular, design: .monospaced))
                .lineLimit(1)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .foregroundColor(Color(white: 0.7))
            .accessibilityLabel("Close this result")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(selected ? Color(white: 0.28) : Color(white: 0.14))
        .foregroundColor(.white)
        .cornerRadius(8)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
    }
}

/// One result: the statement, what it did, its messages, and its rows as a grid with the
/// keys to copy them and to hand them on as a file.
struct ResultPane: View {
    let result: ScriptResult
    let running: Bool
    @Binding var fontSize: Double
    /// A word for the status line ("Copied 1 cell").
    let note: (String) -> Void
    let more: () -> Void
    @State private var selection: GridCell?
    @State private var shared: SharedFile?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if result.hasGrid {
                actions
                if let at = selection {
                    cellLine(at)
                }
                DataGrid(columns: result.columns, rowCount: result.rows.count, cell: result.cell,
                         selection: $selection, fontSize: $fontSize)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $shared) { file in
            ActivityView(items: [file.url])
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: result.statement)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(2)
            Text(verbatim: result.summary)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(result.kind == "error" ? .red : .primary)
            if !result.messages.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(result.messages.enumerated()), id: \.offset) { item in
                            Text(verbatim: item.element)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(result.kind == "error" ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: result.hasGrid ? 52 : .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Menu {
                Button("The cell") {
                    if let at = selection { copy(result.cell(at.row, at.col) ?? "", "1 cell") }
                }
                .disabled(selection == nil)
                Button("Its row") {
                    if let at = selection {
                        copy(GridText.row(at.row, columnCount: result.columns.count, cell: result.cell), "1 row")
                    }
                }
                .disabled(selection == nil)
                Button("Its column") {
                    if let at = selection, at.col < result.columns.count {
                        copy(GridText.column(at.col, name: result.columns[at.col], rowCount: result.rows.count, cell: result.cell),
                             "1 column")
                    }
                }
                .disabled(selection == nil)
                Divider()
                Button("All rows, to paste into a spreadsheet") {
                    copy(GridText.tabbed(columns: result.columns, columnCount: result.columns.count,
                                         rowCount: result.rows.count, cell: result.cell), rowsText)
                }
                Button("All rows, as CSV") {
                    copy(GridText.csv(columns: result.columns, rowCount: result.rows.count, cell: result.cell), rowsText)
                }
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            Button {
                export()
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .fixedSize()
            }
            .buttonStyle(.bordered)
            if result.more {
                Button(action: more) {
                    Text("More rows")
                        .fixedSize()
                }
                .buttonStyle(.bordered)
                .disabled(running)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 7)
    }

    private var rowsText: String {
        return result.rows.count == 1 ? "1 row" : "\(result.rows.count) rows"
    }

    /// The cell that is picked, with all of its text (the grid cuts long values short).
    private func cellLine(_ at: GridCell) -> some View {
        let name = at.col < result.columns.count ? result.columns[at.col] : ""
        let value = result.cell(at.row, at.col)
        return Text(verbatim: name + " = " + (value ?? "NULL"))
            .font(.system(size: 13, design: .monospaced))
            .lineLimit(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(white: 0.16))
    }

    private func copy(_ text: String, _ what: String) {
        UIPasteboard.general.string = text
        note("Copied " + what)
    }

    /// Hands the rows on as a CSV file: Save to Files, AirDrop, Mail and the like.
    private func export() {
        let text = GridText.csv(columns: result.columns, rowCount: result.rows.count, cell: result.cell)
        if let url = GridText.file(named: "result-\(result.number).csv", text: text) {
            shared = SharedFile(url: url)
        } else {
            note("The file could not be written")
        }
    }
}

/// Examples of what a script can hold. A tap puts one into the script.
struct ScriptExamples: View {
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private struct Example: Identifiable {
        let id: Int
        let title: String
        let text: String
    }

    private struct Chapter: Identifiable {
        let id: Int
        let title: String
        let note: String
        let items: [Example]
    }

    private let chapters: [Chapter] = [
        Chapter(id: 0, title: "SQL", note: "SQL runs in a database server job of the system. A query shows its rows in a grid.", items: [
            Example(id: 1, title: "Where am I signed on, and as whom",
                    text: "SELECT CURRENT SERVER, CURRENT USER, CURRENT TIMESTAMP FROM SYSIBM.SYSDUMMY1;"),
            Example(id: 2, title: "The first rows of a file",
                    text: "SELECT * FROM MYLIB.MYFILE FETCH FIRST 100 ROWS ONLY;"),
            Example(id: 3, title: "The files of a library",
                    text: "SELECT TABLE_NAME, TABLE_TEXT FROM QSYS2.SYSTABLES WHERE TABLE_SCHEMA = 'MYLIB' ORDER BY TABLE_NAME;"),
            Example(id: 4, title: "The jobs that use the most processor time",
                    text: "SELECT JOB_NAME, SUBSYSTEM, JOB_STATUS, CPU_TIME FROM TABLE(QSYS2.ACTIVE_JOB_INFO()) ORDER BY CPU_TIME DESC FETCH FIRST 25 ROWS ONLY;"),
        ]),
        Chapter(id: 1, title: "CL commands", note: "Start the line with CL: to run a command. It runs in a job of its own, not in your 5250 session, and shows its messages. A command that would show a screen (DSP, WRK) has nowhere to show it.", items: [
            Example(id: 5, title: "Is an object there", text: "CL: CHKOBJ OBJ(MYLIB/MYFILE) OBJTYPE(*FILE);"),
            Example(id: 6, title: "Call a program", text: "CL: CALL PGM(MYLIB/MYPGM) PARM('A');"),
        ]),
        Chapter(id: 2, title: "Qshell and PASE", note: "QSH: runs a Qshell command line, PASE: one of the PASE shell. What they print comes back as messages.", items: [
            Example(id: 7, title: "List a folder", text: "QSH: ls -l /home;"),
            Example(id: 8, title: "A PASE command", text: "PASE: /QOpenSys/usr/bin/uname -a;"),
        ]),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("End every statement with a semicolon. Run all runs them from the top and stops at the first one that fails; Run one runs the one you pick. A line that starts with -- is a comment.")
                    Text("Each statement gets a tab with its result. Tap a cell to see all of it; Copy and Export are above the grid; two fingers change the size of the type.")
                }
                .font(.subheadline)
                ForEach(chapters) { chapter in
                    Section {
                        ForEach(chapter.items) { item in
                            Button {
                                insert(item.text)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: item.title)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                    Text(verbatim: item.text)
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(AppColors.accent)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                        }
                    } header: {
                        Text(verbatim: chapter.title)
                    } footer: {
                        Text(verbatim: chapter.note)
                    }
                }
            }
            .navigationTitle("Examples")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 380, minHeight: 540)
        .preferredColorScheme(.dark)
        .tint(AppColors.accent)
    }
}

// MARK: - Files (IFS)

struct FileEntry: Decodable, Identifiable, Equatable {
    let name: String
    let dir: Bool
    let size: Int
    let modified: Int

    var id: String { return name }

    var detail: String {
        var parts: [String] = []
        if !dir { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        if modified > 0 {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            parts.append(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(modified))))
        }
        return parts.joined(separator: "  -  ")
    }
}

/// A local file to hand to the share sheet.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// One folder of the integrated file system and what can be done in it.
final class FilesModel: ObservableObject {
    @Published var path = "/"
    @Published var entries: [FileEntry] = []
    @Published var busy = false
    @Published var error = ""

    let title: String
    private let user: String
    private let files: MobileFiles?
    private let queue = DispatchQueue(label: "tn5250.files")

    init(target: ToolTarget) {
        let p = target.profile
        title = p.title
        user = target.user
        files = MobileNewFiles(p.host, 0, p.tls, p.trustAnyCertificate, target.user, target.password)
    }

    /// Starts in the home folder of the user when there is one, else in the root.
    func start() {
        open("/home/" + user.uppercased(), fallback: "/")
    }

    func child(_ name: String) -> String {
        return path == "/" ? "/" + name : path + "/" + name
    }

    var parent: String {
        guard let slash = path.lastIndex(of: "/"), path != "/" else { return "/" }
        let up = String(path[path.startIndex..<slash])
        return up.isEmpty ? "/" : up
    }

    /// Lists a folder and makes it the current one.
    func open(_ dir: String, fallback: String? = nil) {
        guard let files = files else {
            error = "The file server client could not be made."
            return
        }
        busy = true
        queue.async {
            var json = ""
            var failure = ""
            do {
                var problem: NSError?
                json = files.list(dir, error: &problem)
                if let problem = problem { throw problem }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.busy = false
                if !failure.isEmpty {
                    if let other = fallback {
                        self.open(other)
                    } else {
                        self.error = failure
                    }
                    return
                }
                let list = (json.data(using: .utf8)).flatMap { try? JSONDecoder().decode([FileEntry].self, from: $0) } ?? []
                self.error = ""
                self.path = dir
                // Folders first, then by name without regard to case.
                self.entries = list.sorted { a, b in
                    if a.dir != b.dir { return a.dir }
                    return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
                }
            }
        }
    }

    func refresh() {
        open(path)
    }

    /// Runs one change (rename, delete, new folder, upload) and lists the folder again.
    private func change(_ work: @escaping (MobileFiles) throws -> Void) {
        guard let files = files else { return }
        busy = true
        queue.async {
            var failure = ""
            do {
                try work(files)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.busy = false
                self.error = failure
                if failure.isEmpty { self.refresh() }
            }
        }
    }

    func makeFolder(_ name: String) {
        let target = child(name)
        change { try $0.makeDir(target) }
    }

    func rename(_ entry: FileEntry, to name: String) {
        let from = child(entry.name)
        let to = child(name)
        change { try $0.rename(from, to: to) }
    }

    func delete(_ entry: FileEntry) {
        let target = child(entry.name)
        change { try $0.delete(target) }
    }

    /// Copies a file the user picked into the current folder.
    func upload(_ url: URL) {
        let name = url.lastPathComponent
        let target = child(name)
        // The picked file is only readable while its security scope is open: copy it first.
        let scoped = url.startAccessingSecurityScopedResource()
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
        var copyError = ""
        do {
            try FileManager.default.copyItem(at: url, to: local)
        } catch {
            copyError = error.localizedDescription
        }
        if scoped { url.stopAccessingSecurityScopedResource() }
        if !copyError.isEmpty {
            error = copyError
            return
        }
        change { files in
            defer { try? FileManager.default.removeItem(at: local) }
            try files.upload(local.path, path: target)
        }
    }

    /// Brings a file to this device; done gets the local copy, or nil with error set.
    func download(_ entry: FileEntry, done: @escaping (URL?) -> Void) {
        guard let files = files else { return }
        let source = child(entry.name)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let local = folder.appendingPathComponent(entry.name)
        busy = true
        queue.async {
            var failure = ""
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try files.download(source, localPath: local.path)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.busy = false
                self.error = failure
                done(failure.isEmpty ? local : nil)
            }
        }
    }

    /// Runs one call that answers with JSON; done gets the JSON, or what went wrong.
    private func ask(_ call: @escaping (MobileFiles, NSErrorPointer) -> String, done: @escaping (String, String) -> Void) {
        guard let files = files else {
            done("", "The file server client could not be made.")
            return
        }
        queue.async {
            var json = ""
            var failure = ""
            do {
                // A call that returns text hands its error back through a pointer.
                var problem: NSError?
                json = call(files, &problem)
                if let problem = problem { throw problem }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                done(json, failure)
            }
        }
    }

    /// Reads a file as text (at most 1 MB), whatever its name is.
    func read(_ path: String, done: @escaping (FileText?, String) -> Void) {
        ask({ files, problem in files.readText(path, maxBytes: 0, error: problem) }, done: { json, failure in
            let text = (json.data(using: .utf8)).flatMap { try? JSONDecoder().decode(FileText.self, from: $0) }
            done(failure.isEmpty ? text : nil, failure)
        })
    }

    /// Reads the first sheet of an Excel workbook.
    func readSheet(_ path: String, done: @escaping (SheetData?, String) -> Void) {
        ask({ files, problem in files.readSheet(path, error: problem) }, done: { json, failure in
            let sheet = (json.data(using: .utf8)).flatMap { try? JSONDecoder().decode(SheetData.self, from: $0) }
            done(failure.isEmpty ? sheet : nil, failure.isEmpty && sheet == nil ? "The workbook could not be read." : failure)
        })
    }

    /// Saves text over a file, in the form the file was read in; done gets the new form.
    func write(_ path: String, text: String, form: String, done: @escaping (String?, String) -> Void) {
        ask({ files, problem in files.writeText(path, text: text, form: form, error: problem) }, done: { next, failure in
            done(failure.isEmpty ? next : nil, failure)
        })
    }

    /// One file of the current folder for the viewer.
    func source(for entry: FileEntry) -> FileSource {
        let path = child(entry.name)
        return FileSource(
            read: { [weak self] done in self?.read(path, done: done) },
            sheet: { [weak self] done in self?.readSheet(path, done: done) },
            write: { [weak self] text, form, done in self?.write(path, text: text, form: form, done: done) })
    }

    func close() {
        files?.close()
    }
}

struct FilesView: View {
    @StateObject private var model: FilesModel
    @Environment(\.dismiss) private var dismiss
    @State private var viewing: FileEntry?
    @State private var shared: SharedFile?
    @State private var importing = false
    @State private var naming = false
    @State private var newName = ""
    @State private var renaming: FileEntry?
    @State private var deleting: FileEntry?
    /// A file was saved in the viewer: the list is read again when the viewer closes.
    @State private var saved = false

    init(target: ToolTarget) {
        _model = StateObject(wrappedValue: FilesModel(target: target))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.path != "/" {
                        Button {
                            model.open(model.parent)
                        } label: {
                            Label("Up one folder", systemImage: "arrow.up.left")
                        }
                    }
                    if !model.error.isEmpty {
                        Text(verbatim: model.error)
                            .foregroundColor(.red)
                            .font(.subheadline)
                    }
                    if model.entries.isEmpty && !model.busy && model.error.isEmpty {
                        Text("This folder is empty.")
                            .foregroundColor(.secondary)
                    }
                    ForEach(model.entries) { entry in
                        row(entry)
                    }
                } header: {
                    Text(verbatim: model.path)
                        .font(.system(size: 13, design: .monospaced))
                        .textCase(nil)
                }
            }
            .overlay {
                if model.busy { ProgressView() }
            }
            .navigationTitle(Text(verbatim: "Files  -  " + model.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        model.close()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        model.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh")
                    Menu {
                        Button {
                            newName = ""
                            naming = true
                        } label: {
                            Label("New folder", systemImage: "folder.badge.plus")
                        }
                        Button {
                            importing = true
                        } label: {
                            Label("Upload a file", systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add")
                }
            }
            .onAppear {
                if model.entries.isEmpty && model.error.isEmpty { model.start() }
            }
            // The whole screen for a file, not a card in the middle of it.
            .fullScreenCover(item: $viewing, onDismiss: {
                if saved {
                    saved = false
                    model.refresh()
                }
            }, content: { entry in
                FileViewer(name: entry.name, source: model.source(for: entry), onSaved: { saved = true })
                    .preferredColorScheme(.dark)
                    .tint(AppColors.accent)
            })
            .sheet(item: $shared) { file in
                ActivityView(items: [file.url])
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { model.upload(url) }
            }
            .alert("New folder", isPresented: $naming) {
                TextField("Name", text: $newName)
                    .textInputAutocapitalization(.never)
                Button("Create") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { model.makeFolder(name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename", isPresented: renamingShown) {
                TextField("Name", text: $newName)
                    .textInputAutocapitalization(.never)
                Button("Rename") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if let entry = renaming, !name.isEmpty, name != entry.name { model.rename(entry, to: name) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Delete from the host?", isPresented: deletingShown, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let entry = deleting { model.delete(entry) }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text(verbatim: (deleting?.name ?? "") + " is removed from the system. This cannot be undone. A folder must be empty.")
            }
        }
    }

    private var renamingShown: Binding<Bool> {
        return Binding(get: { renaming != nil }, set: { shown in if !shown { renaming = nil } })
    }

    private var deletingShown: Binding<Bool> {
        return Binding(get: { deleting != nil }, set: { shown in if !shown { deleting = nil } })
    }

    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: entry.dir ? "folder.fill" : "doc.text")
                    .foregroundColor(entry.dir ? AppColors.accent : .secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: entry.name)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if !entry.detail.isEmpty {
                        Text(verbatim: entry.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if entry.dir {
                    model.open(model.child(entry.name))
                } else {
                    viewing = entry
                }
            }
            Menu {
                if !entry.dir {
                    Button {
                        model.download(entry) { url in
                            if let url = url { shared = SharedFile(url: url) }
                        }
                    } label: {
                        Label("Download", systemImage: "square.and.arrow.down")
                    }
                }
                Button {
                    newName = entry.name
                    renaming = entry
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    deleting = entry
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 20))
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(Text(verbatim: "Actions for " + entry.name))
        }
    }
}

/// The system share sheet (Save to Files, AirDrop, ...).
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
