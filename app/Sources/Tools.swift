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
        case .sql: ScriptView(target: target)
        case .files: FilesView(target: target)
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

    /// The rows as CSV (RFC 4180): for the share sheet.
    var csv: String {
        func cell(_ text: String) -> String {
            if text.contains(",") || text.contains("\"") || text.contains("\n") || text.contains("\r") {
                return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return text
        }
        var lines = [columns.map(cell).joined(separator: ",")]
        for row in rows {
            lines.append(row.map { cell($0 ?? "") }.joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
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
    @Published var results: [ScriptResult] = []
    @Published var running = false
    @Published var status = "Ready"

    let title: String
    private let script: MobileScript?
    private let key: String
    private let queue = DispatchQueue(label: "tn5250.script")
    private var counter = 0

    init(target: ToolTarget) {
        let p = target.profile
        title = p.title
        let storeKey = "script." + p.id.uuidString
        key = storeKey
        text = UserDefaults.standard.string(forKey: storeKey)
            ?? "-- SQL, CL: commands and QSH: lines. End a statement with ;\nSELECT CURRENT SERVER, CURRENT USER, CURRENT TIMESTAMP FROM SYSIBM.SYSDUMMY1;\n"
        script = MobileNewScript(p.host, 0, p.tls, p.trustAnyCertificate, target.user, target.password)
    }

    /// The statements of the script as it is now.
    var statements: [ScriptStatement] {
        guard let script = script, let data = script.statements(text).data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([ScriptStatement].self, from: data)) ?? []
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
                    self.results.insert(result, at: 0)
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

    init(target: ToolTarget) {
        _model = StateObject(wrappedValue: ScriptModel(target: target))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextEditor(text: $model.text)
                    .font(.system(size: 15, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden)
                    .background(Color(white: 0.10))
                    .frame(minHeight: 110, maxHeight: 240)
                controls
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if model.results.isEmpty {
                            Text("Results appear here, the newest on top.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .padding(.top, 20)
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(model.results) { result in
                            ResultCard(result: result, running: model.running) {
                                model.fetchMore(result.id)
                            }
                        }
                    }
                    .padding(12)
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
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button {
                model.run(model.statements)
            } label: {
                Label("Run all", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.running)
            Menu {
                ForEach(model.statements) { statement in
                    Button(statement.label) { model.run([statement]) }
                }
            } label: {
                Label("Run one", systemImage: "play")
            }
            .buttonStyle(.bordered)
            .disabled(model.running)
            if model.running {
                Button(role: .destructive) {
                    model.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                ProgressView()
            }
            Spacer()
            Button("Clear") { model.results = [] }
                .disabled(model.results.isEmpty || model.running)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AppColors.bar)
    }
}

/// One result: the statement, what it did, messages, and the rows as a grid.
struct ResultCard: View {
    let result: ScriptResult
    let running: Bool
    let more: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(verbatim: "\(result.number)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(white: 0.3))
                    .cornerRadius(4)
                Text(verbatim: result.statement)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(3)
                Spacer(minLength: 6)
                if result.kind == "rows" && !result.rows.isEmpty {
                    ShareLink(item: result.csv) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share as CSV")
                }
            }
            Text(verbatim: result.summary)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(result.kind == "error" ? .red : .primary)
            ForEach(Array(result.messages.enumerated()), id: \.offset) { item in
                Text(verbatim: item.element)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(result.kind == "error" ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if result.kind == "rows" && !result.columns.isEmpty {
                ResultGrid(columns: result.columns, rows: result.rows)
                if result.more {
                    Button("More rows", action: more)
                        .buttonStyle(.bordered)
                        .disabled(running)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.card)
        .cornerRadius(12)
    }
}

/// Rows and columns in a fixed-width type; it scrolls sideways when it is wider than the screen.
struct ResultGrid: View {
    let columns: [String]
    let rows: [[String?]]

    /// The width of each column in points: the widest of the name and the first rows.
    private var widths: [CGFloat] {
        var lengths = columns.map { $0.count }
        for row in rows.prefix(200) {
            for (index, value) in row.enumerated() where index < lengths.count {
                lengths[index] = max(lengths[index], (value ?? "-").count)
            }
        }
        return lengths.map { CGFloat(min(max($0, 3), 44)) * 7.9 + 18 }
    }

    var body: some View {
        let widths = self.widths
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(columns.indices, id: \.self) { index in
                        Text(verbatim: columns[index])
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .frame(width: widths[index], alignment: .leading)
                    }
                }
                .padding(.vertical, 5)
                .background(Color(white: 0.22))
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(columns.indices, id: \.self) { c in
                            Text(verbatim: c < rows[r].count ? (rows[r][c] ?? "-") : "")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundColor(c < rows[r].count && rows[r][c] == nil ? .secondary : .primary)
                                .lineLimit(1)
                                .frame(width: widths[c], alignment: .leading)
                        }
                    }
                    .padding(.vertical, 3)
                    .background(r % 2 == 1 ? Color(white: 0.17) : Color.clear)
                }
            }
            .padding(.horizontal, 6)
        }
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

/// The text of a file as the Go core read it.
struct FileText: Decodable {
    let text: String
    let ccsid: Int
    let truncated: Bool
    let binary: Bool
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

    /// Reads a file as text (at most 1 MB).
    func read(_ entry: FileEntry, done: @escaping (FileText?, String) -> Void) {
        guard let files = files else { return }
        let source = child(entry.name)
        queue.async {
            var json = ""
            var failure = ""
            do {
                var problem: NSError?
                json = files.readText(source, maxBytes: 0, error: &problem)
                if let problem = problem { throw problem }
            } catch {
                failure = error.localizedDescription
            }
            let text = (json.data(using: .utf8)).flatMap { try? JSONDecoder().decode(FileText.self, from: $0) }
            DispatchQueue.main.async {
                done(text, failure)
            }
        }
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
            .sheet(item: $viewing) { entry in
                FileTextView(model: model, entry: entry)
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

/// A file of the host as text.
struct FileTextView: View {
    @ObservedObject var model: FilesModel
    let entry: FileEntry
    @Environment(\.dismiss) private var dismiss
    @State private var file: FileText?
    @State private var failure = ""
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                } else if !failure.isEmpty {
                    Text(verbatim: failure)
                        .foregroundColor(.red)
                        .padding()
                } else if let file = file, file.binary {
                    Text("This file is not text. Use Download in the list to get it onto this device.")
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(30)
                } else if let file = file {
                    ScrollView([.vertical, .horizontal]) {
                        Text(verbatim: file.text)
                            .font(.system(size: 13, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .safeAreaInset(edge: .bottom) {
                        Text(verbatim: "CCSID \(file.ccsid)" + (file.truncated ? "  -  only the first part is shown" : ""))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(AppColors.bar)
                    }
                }
            }
            .navigationTitle(Text(verbatim: entry.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                model.read(entry) { text, error in
                    file = text
                    failure = text == nil && error.isEmpty ? "The file could not be read." : error
                    loading = false
                }
            }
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
