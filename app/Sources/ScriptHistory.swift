import SwiftUI
import UIKit

/// One statement that was run in Run SQL Scripts.
struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var at: Date
    /// The name of the connection it ran on.
    var system: String
    /// What came of it: "25 rows, 416 ms", or the message of the host.
    var outcome: String
    var failed: Bool
}

/// The statements that were run, the newest first. They stay on this device, in a file of
/// the app; the oldest go when there are more than `keep`.
final class ScriptHistory: ObservableObject {
    static let shared = ScriptHistory(file: "sql-history.json")
    /// Statements that never ran, for the pictures of a test run.
    static let samples = ScriptHistory(file: nil)

    @Published private(set) var entries: [HistoryEntry] = []

    private static let keep = 1000
    private let url: URL?
    private let queue = DispatchQueue(label: "tn5250.history")

    private init(file: String?) {
        guard let file = file else {
            url = nil
            entries = ScriptHistory.sampleEntries()
            return
        }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        url = folder?.appendingPathComponent(file)
        guard let url = url, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        entries = (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    /// Notes a statement that just ran. Call on the main thread.
    func add(text: String, system: String, outcome: String, failed: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return }
        entries.insert(HistoryEntry(text: trimmed, at: Date(), system: system, outcome: outcome, failed: failed), at: 0)
        if entries.count > ScriptHistory.keep {
            entries.removeLast(entries.count - ScriptHistory.keep)
        }
        save()
    }

    func remove(_ id: UUID) {
        entries.removeAll(where: { $0.id == id })
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        guard let url = url else { return }
        let snapshot = entries
        queue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            guard let data = try? encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func sampleEntries() -> [HistoryEntry] {
        let now = Date()
        let hour = 3600.0
        let day = 24 * hour
        func entry(_ ago: Double, _ text: String, _ outcome: String, failed: Bool = false) -> HistoryEntry {
            return HistoryEntry(text: text, at: now.addingTimeInterval(-ago), system: "Demo", outcome: outcome, failed: failed)
        }
        return [
            entry(0.1 * hour, "SELECT ORDNO, CUSTOMER, ITEM, QTY, PRICE FROM SALES.ORDERS\n  WHERE SHIPDATE IS NULL ORDER BY ORDNO", "60 rows, more available, 38 ms"),
            entry(0.2 * hour, "CL: CHKOBJ OBJ(SALES/ORDERS) OBJTYPE(*FILE)", "Done, 12 ms"),
            entry(0.3 * hour, "SELECT * FROM SALES.ORDRES", "SQL0204  ORDRES in SALES type *FILE not found.", failed: true),
            entry(1 * day + 2 * hour, "SELECT JOB_NAME, SUBSYSTEM, CPU_TIME FROM TABLE(QSYS2.ACTIVE_JOB_INFO())\n  ORDER BY CPU_TIME DESC FETCH FIRST 25 ROWS ONLY", "25 rows, 204 ms"),
            entry(3 * day, "UPDATE SALES.ORDERS SET SHIPDATE = CURRENT DATE WHERE ORDNO = 100231", "1 row affected, 41 ms"),
            entry(9 * day, "SELECT TABLE_NAME, TABLE_TEXT FROM QSYS2.SYSTABLES WHERE TABLE_SCHEMA = 'SALES'", "14 rows, 96 ms"),
            entry(40 * day, "QSH: ls -l /home", "Done, 310 ms"),
            entry(120 * day, "SELECT CURRENT SERVER, CURRENT USER FROM SYSIBM.SYSDUMMY1", "1 row, 22 ms"),
        ]
    }
}

/// The statements of one stretch of time, under one heading.
struct HistorySection: Identifiable {
    let id: Int
    let title: String
    var entries: [HistoryEntry]
}

enum HistoryGroups {
    /// Where a time falls, seen from now: today, yesterday, a day of this week by its name,
    /// last week, earlier this month, last month, or before that. The number puts the
    /// headings in order.
    static func place(_ date: Date, now: Date, calendar: Calendar) -> (order: Int, title: String) {
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        if day >= today { return (0, "Today") }
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if days == 1 { return (1, "Yesterday") }
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        if day >= week {
            let names = calendar.weekdaySymbols
            let index = calendar.component(.weekday, from: day) - 1
            return (1 + days, index >= 0 && index < names.count ? names[index] : "This week")
        }
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: week) ?? week
        if day >= lastWeek { return (10, "Last week") }
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? today
        if day >= month { return (11, "Earlier this month") }
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: month) ?? month
        if day >= lastMonth { return (12, "Last month") }
        return (13, "Older")
    }

    /// Entries (the newest first) under their headings.
    static func sections(_ entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current) -> [HistorySection] {
        var out: [HistorySection] = []
        for entry in entries {
            let at = place(entry.at, now: now, calendar: calendar)
            if let last = out.indices.last, out[last].id == at.order {
                out[last].entries.append(entry)
            } else {
                out.append(HistorySection(id: at.order, title: at.title, entries: [entry]))
            }
        }
        return out
    }
}

/// The history of Run SQL Scripts: what ran, when, where and what came of it.
struct ScriptHistoryView: View {
    @ObservedObject var store: ScriptHistory
    /// The connection the tool is open on.
    let system: String
    /// Puts a statement into the script.
    let use: (String) -> Void
    /// Puts a statement into the script and runs it.
    let run: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var everywhere = false
    @State private var confirmClear = false

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dayAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var shown: [HistoryEntry] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return store.entries.filter { entry in
            if !everywhere && entry.system != system { return false }
            return needle.isEmpty || entry.text.lowercased().contains(needle)
        }
    }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, prompt: "Find a statement")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear") { confirmClear = true }
                            .disabled(store.entries.isEmpty)
                    }
                }
                .confirmationDialog("Clear the whole history?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("Clear the history", role: .destructive) { store.clear() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("The statements of every connection are removed from this device.")
                }
        }
        .preferredColorScheme(.dark)
        .tint(AppColors.accent)
    }

    private var list: some View {
        let sections = HistoryGroups.sections(shown)
        return List {
            Section {
                Picker("Connection", selection: $everywhere) {
                    Text(verbatim: system).tag(false)
                    Text("All connections").tag(true)
                }
                .pickerStyle(.segmented)
            }
            if sections.isEmpty {
                Section {
                    Text(store.entries.isEmpty ? "Every statement you run is kept here with its time and what came of it."
                                               : "No statement matches.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        row(entry, timeOnly: section.id <= 1)
                    }
                } header: {
                    Text(verbatim: section.title)
                }
            }
        }
    }

    private func row(_ entry: HistoryEntry, timeOnly: Bool) -> some View {
        let when = timeOnly ? ScriptHistoryView.time.string(from: entry.at) : ScriptHistoryView.dayAndTime.string(from: entry.at)
        return Button {
            use(entry.text)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: entry.text)
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    Text(verbatim: when)
                    if everywhere {
                        Text(verbatim: entry.system)
                    }
                    Text(verbatim: entry.outcome)
                        .foregroundColor(entry.failed ? .red : AppColors.accent)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                store.remove(entry.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                run(entry.text)
                dismiss()
            } label: {
                Label("Run", systemImage: "play.fill")
            }
            .tint(AppColors.accent)
        }
        .contextMenu {
            Button {
                UIPasteboard.general.string = entry.text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button {
                run(entry.text)
                dismiss()
            } label: {
                Label("Run again", systemImage: "play.fill")
            }
            Button(role: .destructive) {
                store.remove(entry.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}
