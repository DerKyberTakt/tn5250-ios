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
        case .sql: return "cylinder.split.1x2"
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
    private static let sampleNames = ["grid": "orders.csv", "dump": "libmain.a", "cl": "NIGHTLY.clle"]

    var body: some View {
        switch target.kind {
        case .sql:
            ScriptView(target: target)
        case .files:
            if target.sample.isEmpty {
                FilesView(target: target)
            } else if target.sample == "doc" {
                DocumentViewer(document: Documents.sample())
            } else {
                FileViewer(name: ToolHost.sampleNames[target.sample] ?? "ORDCHK.rpgle",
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

    var failed: Bool {
        return kind == "error"
    }

    var summary: String {
        let time = ", \(elapsedMs) ms"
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

/// One entry of the console: a statement that ran, when, and what came of it.
struct ConsoleEntry: Identifiable {
    let id = UUID()
    let number: Int
    let at: Date
    let statement: String
    let summary: String
    let messages: [String]
    let failed: Bool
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

/// A script and what it produced for one connection: a console that lists every statement
/// that ran, and a grid for each one that gave rows. The calls into the core block, so
/// they run on a queue of their own; published values change on the main thread.
final class ScriptModel: ObservableObject {
    @Published var text = ""
    /// Every statement that ran, the oldest first.
    @Published var console: [ConsoleEntry] = []
    /// The statements that gave rows, the oldest first: the tabs beside the console.
    @Published var results: [ScriptResult] = []
    /// The result whose tab is open; nil is the console.
    @Published var selected: UUID?
    @Published var running = false
    @Published var status = "Ready"

    let title: String
    private let script: MobileScript?
    private let history: ScriptHistory?
    private let queue = DispatchQueue(label: "tn5250.script")
    private var counter = 0
    /// Older grids go when there are more than this many.
    private static let keep = 30
    private static let keepConsole = 300

    init(target: ToolTarget) {
        let p = target.profile
        title = p.title
        if !target.sample.isEmpty {
            // Pictures of a test run: a script and results that come from no host.
            script = nil
            history = nil
            text = "SELECT ORDNO, CUSTOMER, ITEM, QTY, PRICE FROM SALES.ORDERS\n  WHERE SHIPDATE IS NULL ORDER BY ORDNO; -- open orders\nCL: CHKOBJ OBJ(SALES/ORDERS) OBJTYPE(*FILE);\nSELECT COUNT(*) AS ORDERS, 'open' AS STATE FROM SALES.ORDERS;\n"
            for result in ScriptModel.sampleResults() {
                counter += 1
                var numbered = result
                numbered.number = counter
                note(numbered)
                if numbered.hasGrid { results.append(numbered) }
            }
            selected = results.first?.id
            status = "Ready  -  job 123456/QUSER/QZRCSRVS"
            return
        }
        // Earlier versions kept the last script; it starts empty now and History has the rest.
        UserDefaults.standard.removeObject(forKey: "script." + p.id.uuidString)
        history = ScriptHistory.shared
        script = MobileNewScript(p.host, 0, p.tls, p.trustAnyCertificate, target.user, target.password)
    }

    /// The demo has no host: Run answers with the canned results once more.
    private func replaySample() {
        running = true
        status = "Running..."
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            var first: UUID?
            for result in ScriptModel.sampleResults() {
                self.counter += 1
                var numbered = result
                numbered.number = self.counter
                self.note(numbered)
                if numbered.hasGrid {
                    self.results.append(numbered)
                    if first == nil { first = numbered.id }
                }
            }
            if let first = first { self.selected = first }
            self.running = false
            self.status = "Ready  -  demo data, no system"
        }
    }

    private static func sampleResults() -> [ScriptResult] {
        var rows = ScriptResult(statement: "SELECT ORDNO, CUSTOMER, ITEM, QTY, PRICE FROM SALES.ORDERS\n  WHERE SHIPDATE IS NULL ORDER BY ORDNO")
        rows.kind = "rows"
        rows.columns = ["ORDNO", "CUSTOMER", "ITEM", "QTY", "PRICE", "SHIPDATE"]
        rows.rows = (1...60).map { n -> [String?] in
            ["\(100200 + n)", "Sample Customer \(n % 7 + 1), Inc.", "ITEM-\(n * 37 % 900 + 100)", "\(n % 12 + 1)",
             "\(n * 3 % 40 + 5).50", nil]
        }
        rows.more = true
        rows.elapsedMs = 38
        var command = ScriptResult(statement: "CL: CHKOBJ OBJ(SALES/ORDERS) OBJTYPE(*FILE)")
        command.elapsedMs = 12
        var count = ScriptResult(statement: "SELECT COUNT(*) AS ORDERS, 'open' AS STATE FROM SALES.ORDERS")
        count.kind = "rows"
        count.columns = ["ORDERS", "STATE"]
        count.rows = [["60", "open"]]
        count.elapsedMs = 9
        var failed = ScriptResult(statement: "SELECT * FROM SALES.ORDRES")
        failed.kind = "error"
        failed.messages = ["SQL0204  ORDRES in SALES type *FILE not found."]
        return [rows, command, count, failed]
    }

    /// The result of the open tab; nil while the console is open.
    var current: ScriptResult? {
        guard let id = selected else { return nil }
        return results.first(where: { $0.id == id })
    }

    /// The statements of a text.
    func statements(of text: String) -> [ScriptStatement] {
        guard let script = script, let data = script.statements(text).data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ScriptStatement].self, from: data)) ?? []
    }

    /// The statements of the script as it is now.
    var statements: [ScriptStatement] {
        return statements(of: text)
    }

    /// Puts a statement at the end of the script, on a line of its own.
    func insert(_ statement: String) {
        var next = text
        if !next.isEmpty && !next.hasSuffix("\n") { next += "\n" }
        var added = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        if !added.hasSuffix(";") { added += ";" }
        text = next + added + "\n"
    }

    /// The console as text, for the clipboard.
    var consoleText: String {
        return console.map { entry -> String in
            ([entry.statement, entry.summary] + entry.messages).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// Lists a statement that ran in the console and in the history.
    private func note(_ result: ScriptResult) {
        console.append(ConsoleEntry(number: result.number, at: Date(), statement: result.statement,
                                    summary: result.summary, messages: result.messages, failed: result.failed))
        if console.count > ScriptModel.keepConsole {
            console.removeFirst(console.count - ScriptModel.keepConsole)
        }
        let outcome = result.failed ? (result.messages.first ?? "Failed") : result.summary
        history?.add(text: result.statement, system: title, outcome: outcome, failed: result.failed)
    }

    /// Runs statements in order and stops at the first one the host refuses. A statement
    /// that gives rows opens a tab; the console shows when one fails or none gave rows.
    func run(_ list: [ScriptStatement]) {
        if script == nil && history == nil && !running && !list.isEmpty {
            replaySample()
            return
        }
        guard !running, let script = script, !list.isEmpty else { return }
        running = true
        status = list.count == 1 ? "Running..." : "Running \(list.count) statements..."
        // The core keeps one query open: older results cannot fetch more rows any longer.
        for index in results.indices { results[index].more = false }
        queue.async {
            var failed = false
            var done = 0
            var grids = 0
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
                failed = result.failed
                done += 1
                if result.hasGrid { grids += 1 }
                DispatchQueue.main.sync {
                    self.counter += 1
                    result.number = self.counter
                    for index in self.results.indices { self.results[index].more = false }
                    self.note(result)
                    if result.hasGrid {
                        self.results.append(result)
                        if self.results.count > ScriptModel.keep {
                            self.results.removeFirst(self.results.count - ScriptModel.keep)
                        }
                        self.selected = result.id
                    } else if result.failed {
                        self.selected = nil
                    }
                }
                if failed { break }
            }
            let job = script.job()
            let total = grids
            let stopped = failed
            let ran = done
            DispatchQueue.main.async {
                self.running = false
                if stopped {
                    self.status = ran < list.count ? "Stopped at a failed statement (\(ran) of \(list.count))" : "Failed"
                } else {
                    if total == 0 { self.selected = nil }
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
                    self.console.append(ConsoleEntry(number: self.results[index].number, at: Date(),
                                                     statement: "More rows of " + self.results[index].tabLabel,
                                                     summary: "Failed", messages: [failure], failed: true))
                    self.status = "The next rows could not be fetched; see the console"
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

    /// Empties the console and closes every tab.
    func clear() {
        results = []
        console = []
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

/// Run SQL Scripts: a row of keys on top, the script, a bar with the console and a tab for
/// each result, and under it the console or the grid of the open tab. Running rolls the
/// script up so the results have the screen; the bar pulls it down again.
struct ScriptView: View {
    @StateObject private var model: ScriptModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("grid.fontSize") private var gridSize = 13.0
    @State private var showExamples = false
    @State private var showHistory: Bool
    /// The script is rolled up under the bar.
    @State private var folded = false
    /// The script has the keyboard.
    @State private var typing = false
    @State private var selection: GridCell?
    @State private var shared: SharedFile?
    @State private var proxy = CodeEditorProxy()
    private let history: ScriptHistory

    /// The keys on top of the keyboard: what SQL needs and a phone keyboard hides.
    private static let keys = ["Tab", "*", "'", "(", ")", ",", "=", ";", ".", "_", "%", "<", ">", "\u{2190}", "\u{2192}"]
    private static let headerHeight: CGFloat = 46
    private static let barHeight: CGFloat = 42

    init(target: ToolTarget) {
        _model = StateObject(wrappedValue: ScriptModel(target: target))
        _showHistory = State(initialValue: target.sample == "history")
        history = target.sample.isEmpty ? ScriptHistory.shared : ScriptHistory.samples
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                header
                editor
                    .frame(height: editorHeight(geo.size.height))
                    .clipped()
                    .opacity(folded ? 0 : 1)
                    .rotation3DEffect(.degrees(folded && !reduceMotion ? -70 : 0), axis: (x: 1, y: 0, z: 0),
                                      anchor: .top, perspective: 0.5)
                    .allowsHitTesting(!folded)
                bar
                pane
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                statusLine
            }
        }
        .background(AppColors.page.ignoresSafeArea())
        .onChange(of: model.selected) { _ in selection = nil }
        .sheet(item: $shared) { file in
            ActivityView(items: [file.url])
        }
        .sheet(isPresented: $showHistory) {
            ScriptHistoryView(store: history, system: model.title,
                              use: { statement in use(statement, run: false) },
                              run: { statement in use(statement, run: true) })
        }
    }

    /// How high the script stands: nothing while it is rolled up, nearly all there is while
    /// it is typed in, and a third of the screen beside results.
    private func editorHeight(_ total: CGFloat) -> CGFloat {
        if folded { return 0 }
        let rest = total - ScriptView.headerHeight - ScriptView.barHeight - 26
        if typing { return max(rest - 64, 90) }
        if model.console.isEmpty { return max(rest * 0.5, 120) }
        return min(max(rest * 0.34, 96), 300)
    }

    private func setFolded(_ on: Bool) {
        if on == folded { return }
        if on { proxy.endEditing() }
        if reduceMotion {
            folded = on
        } else {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { folded = on }
        }
    }

    // MARK: the keys on top

    private var header: some View {
        HStack(spacing: 0) {
            Button {
                model.close()
                dismiss()
            } label: {
                keyImage("xmark")
            }
            .accessibilityLabel("Close")
            if sizeClass == .regular {
                Text(verbatim: "SQL  -  " + model.title)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.leading, 6)
            }
            Spacer(minLength: 0)
            if model.running {
                ProgressView()
                    .padding(.horizontal, 8)
                Button {
                    model.stop()
                } label: {
                    keyImage("stop.fill")
                }
                .tint(.red)
                .accessibilityLabel("Stop")
            } else {
                runOneKey
                Button {
                    run(model.statements)
                } label: {
                    keyImage("forward.fill")
                }
                .accessibilityLabel("Run all")
            }
            copyKey
            Button {
                export()
            } label: {
                keyImage("square.and.arrow.up")
            }
            .disabled(model.current == nil)
            .accessibilityLabel("Export the rows")
            Button {
                proxy.endEditing()
                showHistory = true
            } label: {
                keyImage("clock.arrow.circlepath")
            }
            .accessibilityLabel("History")
            moreKey
            Button {
                showExamples = true
            } label: {
                keyImage("info.circle")
            }
            .accessibilityLabel("Examples")
            .popover(isPresented: $showExamples) {
                ScriptExamples { example in
                    model.insert(example)
                    showExamples = false
                    setFolded(false)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: ScriptView.headerHeight)
        .background(AppColors.bar)
    }

    private func keyImage(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 38, height: 42)
            .contentShape(Rectangle())
    }

    /// Run: the statement the cursor is in, or the selected text. Held down it lists the
    /// statements to pick one.
    private var runOneKey: some View {
        Menu {
            ForEach(model.statements) { statement in
                Button(statement.label) { run([statement]) }
            }
        } label: {
            keyImage("play.fill")
        } primaryAction: {
            runAtCursor()
        }
        .accessibilityLabel("Run the statement at the cursor")
    }

    private var copyKey: some View {
        Menu {
            if let result = model.current {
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
                                         rowCount: result.rows.count, cell: result.cell), rowsText(result))
                }
                Button("All rows, as CSV") {
                    copy(GridText.csv(columns: result.columns, rowCount: result.rows.count, cell: result.cell), rowsText(result))
                }
            } else {
                Button("The console") { copy(model.consoleText, "the console") }
                    .disabled(model.console.isEmpty)
            }
        } label: {
            keyImage("doc.on.doc")
        }
        .accessibilityLabel("Copy")
    }

    private var moreKey: some View {
        Menu {
            Button {
                model.clear()
            } label: {
                Label("Clear the console and the tabs", systemImage: "trash")
            }
            .disabled(model.console.isEmpty || model.running)
            Button {
                model.text = ""
                setFolded(false)
            } label: {
                Label("Empty the script", systemImage: "delete.left")
            }
            .disabled(model.text.isEmpty)
            Button {
                if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                    model.insert(pasted)
                    setFolded(false)
                }
            } label: {
                Label("Paste a statement", systemImage: "doc.on.clipboard")
            }
        } label: {
            keyImage("ellipsis.circle")
        }
        .accessibilityLabel("More")
    }

    // MARK: the script

    /// The script. An empty one shows a hint in grey that is not part of the text.
    private var editor: some View {
        ZStack(alignment: .topLeading) {
            CodeEditor(text: $model.text, language: "sql", fontSize: 16, monospaced: false,
                       keys: ScriptView.keys, proxy: proxy, onFocus: { on in focusChanged(on) })
            if model.text.isEmpty {
                Text("SQL, CL: and QSH: statements, each ended with a semicolon.")
                    .font(.system(size: 16))
                    .foregroundColor(Color(white: 0.42))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    private func focusChanged(_ on: Bool) {
        typing = on
        if on && folded { setFolded(false) }
    }

    // MARK: the bar between the script and what it produced

    private var bar: some View {
        HStack(spacing: 0) {
            Button {
                setFolded(!folded)
            } label: {
                Image(systemName: folded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 40, height: ScriptView.barHeight)
                    .contentShape(Rectangle())
            }
            .foregroundColor(Color(white: 0.75))
            .accessibilityLabel(folded ? "Show the script" : "Hide the script")
            tabs
        }
        .frame(height: ScriptView.barHeight)
        .background(Color(white: 0.05))
        // Pulled down the bar shows the script, pushed up it rolls it away.
        .simultaneousGesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    let down = value.translation.height
                    if abs(down) < abs(value.translation.width) { return }
                    if down > 22 {
                        setFolded(false)
                    } else if down < -22 {
                        setFolded(true)
                    }
                }
        )
    }

    /// The console and a tab for each result; the newest one comes into view.
    private var tabs: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ConsoleTab(selected: model.current == nil, failed: model.console.last?.failed ?? false,
                               count: model.console.count)
                        .onTapGesture { model.selected = nil }
                        .id("console")
                    ForEach(model.results) { result in
                        ResultTab(result: result, selected: result.id == model.current?.id,
                                  select: { model.selected = result.id }, close: { model.close(result.id) })
                            .id(result.id)
                    }
                }
                .padding(.trailing, 8)
                .padding(.vertical, 5)
            }
            .onChange(of: model.selected) { id in
                withAnimation {
                    if let id = id {
                        reader.scrollTo(id, anchor: .trailing)
                    } else {
                        reader.scrollTo("console", anchor: .leading)
                    }
                }
            }
        }
    }

    @ViewBuilder private var pane: some View {
        if let result = model.current {
            ResultPane(result: result, running: model.running, fontSize: $gridSize, selection: $selection,
                       more: { model.fetchMore(result.id) }, scrolled: { top in gridScrolled(top) })
                .id(result.id)
        } else {
            ConsoleView(entries: model.console)
        }
    }

    /// The rows were pushed up: the script makes room for them.
    private func gridScrolled(_ top: CGFloat) {
        if top < -28 && !folded && !typing {
            setFolded(true)
        }
    }

    private var statusLine: some View {
        Text(verbatim: model.title + "  -  " + model.status)
            .font(.system(size: 12))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(AppColors.bar)
    }

    // MARK: what the keys do

    /// Runs statements: the keyboard goes, the script rolls up, the results have the screen.
    private func run(_ list: [ScriptStatement]) {
        if list.isEmpty {
            model.status = "There is no statement to run"
            return
        }
        proxy.endEditing()
        setFolded(true)
        model.run(list)
    }

    private func runAtCursor() {
        let picked = proxy.selectedText
        if !picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            run(model.statements(of: picked))
            return
        }
        let list = model.statements
        let line = proxy.cursorLine
        if let at = list.last(where: { $0.line <= line }) ?? list.first {
            run([at])
        } else {
            run([])
        }
    }

    /// A statement of the history or of the examples goes into the script.
    private func use(_ statement: String, run now: Bool) {
        model.insert(statement)
        if now {
            // The sheet closes first; the run starts when it is gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                run(model.statements(of: statement))
            }
        } else {
            setFolded(false)
        }
    }

    private func rowsText(_ result: ScriptResult) -> String {
        return result.rows.count == 1 ? "1 row" : "\(result.rows.count) rows"
    }

    private func copy(_ text: String, _ what: String) {
        UIPasteboard.general.string = text
        model.status = "Copied " + what
    }

    /// Hands the rows of the open tab on as a CSV file: Save to Files, AirDrop, Mail and the like.
    private func export() {
        guard let result = model.current else { return }
        let text = GridText.csv(columns: result.columns, rowCount: result.rows.count, cell: result.cell)
        if let url = GridText.file(named: "result-\(result.number).csv", text: text) {
            shared = SharedFile(url: url)
        } else {
            model.status = "The file could not be written"
        }
    }
}

/// The tab of the console. A red dot says the newest statement failed.
struct ConsoleTab: View {
    let selected: Bool
    let failed: Bool
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 12, weight: .semibold))
            Text("Console")
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .lineLimit(1)
            if failed && !selected {
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(selected ? Color(white: 0.28) : Color(white: 0.14))
        .foregroundColor(.white)
        .cornerRadius(8)
        .contentShape(Rectangle())
        .accessibilityLabel("Console, \(count) statements")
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
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color(white: selected ? 0.5 : 0.3))
                .cornerRadius(4)
            Text(verbatim: result.tabLabel)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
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
        .frame(height: 32)
        .background(selected ? Color(white: 0.28) : Color(white: 0.14))
        .foregroundColor(.white)
        .cornerRadius(8)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
    }
}

/// The rows of one result: one line that says how many, then the grid.
struct ResultPane: View {
    let result: ScriptResult
    let running: Bool
    @Binding var fontSize: Double
    @Binding var selection: GridCell?
    let more: () -> Void
    /// How far the rows are pushed up (negative), for the script to make room.
    let scrolled: (CGFloat) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(verbatim: result.summary)
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if result.more {
                    Button(action: more) {
                        Text("More rows")
                            .font(.footnote.weight(.semibold))
                            .fixedSize()
                    }
                    .disabled(running)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            if let at = selection {
                cellLine(at)
            }
            DataGrid(columns: result.columns, rowCount: result.rows.count, cell: result.cell,
                     selection: $selection, fontSize: $fontSize, onScroll: scrolled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The cell that is picked, with all of its text (the grid cuts long values short).
    private func cellLine(_ at: GridCell) -> some View {
        let name = at.col < result.columns.count ? result.columns[at.col] : ""
        let value = result.cell(at.row, at.col)
        return Text(verbatim: name + " = " + (value ?? "NULL"))
            .font(.system(size: 13))
            .lineLimit(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(white: 0.16))
    }
}

/// The console: every statement that ran, when, what came of it and what the host said.
struct ConsoleView: View {
    let entries: [ConsoleEntry]

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()

    var body: some View {
        if entries.isEmpty {
            Text("What you run is listed here with its time and what the host answered. A statement that gives rows opens a tab of its own beside the console.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(entries) { entry in
                            row(entry)
                                .id(entry.id)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    if let last = entries.last { reader.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: entries.count) { _ in
                    if let last = entries.last {
                        withAnimation { reader.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }

    private func row(_ entry: ConsoleEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: ConsoleView.clock.string(from: entry.at))
                    .foregroundColor(.secondary)
                Text(verbatim: "#\(entry.number)")
                    .foregroundColor(.secondary)
                Text(verbatim: entry.summary)
                    .fontWeight(.semibold)
                    .foregroundColor(entry.failed ? .red : AppColors.accent)
            }
            .font(.system(size: 12))
            Text(verbatim: entry.statement)
                .font(.system(size: 14))
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ForEach(Array(entry.messages.enumerated()), id: \.offset) { item in
                Text(verbatim: item.element)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(entry.failed ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        Chapter(id: 1, title: "CL commands", note: "Start the line with CL: to run a command. It runs in a job of its own, not in your 5250 session, and shows its messages in the console. A command that would show a screen (DSP, WRK) has nowhere to show it.", items: [
            Example(id: 5, title: "Is an object there", text: "CL: CHKOBJ OBJ(MYLIB/MYFILE) OBJTYPE(*FILE);"),
            Example(id: 6, title: "Call a program", text: "CL: CALL PGM(MYLIB/MYPGM) PARM('A');"),
        ]),
        Chapter(id: 2, title: "Qshell and PASE", note: "QSH: runs a Qshell command line, PASE: one of the PASE shell. What they print comes back in the console.", items: [
            Example(id: 7, title: "List a folder", text: "QSH: ls -l /home;"),
            Example(id: 8, title: "A PASE command", text: "PASE: /QOpenSys/usr/bin/uname -a;"),
        ]),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("End every statement with a semicolon. The play key runs the statement the cursor is in, or the text you selected; held down it lists the statements. The double play key runs them all from the top and stops at the first one that fails. A line that starts with -- is a comment.")
                    Text("Running rolls the script up so the results have the screen. Pull the bar with the tabs down to see the script again, push it up to hide it.")
                    Text("The console lists everything that ran. Each statement that gives rows gets a tab beside it: tap a cell to see all of it, copy and export with the keys on top, two fingers change the size of the type. The clock key has every statement you ran before.")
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
                                        .font(.system(size: 12))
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
            write: { [weak self] text, form, done in self?.write(path, text: text, form: form, done: done) },
            path: path)
    }

    func close() {
        files?.close()
    }
}

struct FilesView: View {
    @StateObject private var model: FilesModel
    @Environment(\.dismiss) private var dismiss
    @State private var viewing: FileEntry?
    /// A file that was brought over to be shown as a document (a PDF, a Word document, a photo).
    @State private var document: LocalDocument?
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
            .fullScreenCover(item: $document) { file in
                DocumentViewer(document: file)
                    .preferredColorScheme(.dark)
                    .tint(AppColors.accent)
            }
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

    /// Brings a file to this device and shows it as a document.
    private func show(_ entry: FileEntry) {
        model.download(entry) { url in
            if let url = url { document = LocalDocument(name: entry.name, url: url) }
        }
    }

    private func icon(_ entry: FileEntry) -> String {
        if entry.dir { return "folder.fill" }
        return Documents.shows(entry.name) ? "doc.richtext" : "doc.text"
    }

    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon(entry))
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
                } else if Documents.shows(entry.name) {
                    show(entry)
                } else {
                    viewing = entry
                }
            }
            Menu {
                if !entry.dir {
                    if Documents.shows(entry.name) {
                        Button {
                            viewing = entry
                        } label: {
                            Label("Open as text or bytes", systemImage: "doc.plaintext")
                        }
                    } else {
                        Button {
                            show(entry)
                        } label: {
                            Label("Open as a document", systemImage: "doc.richtext")
                        }
                    }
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
