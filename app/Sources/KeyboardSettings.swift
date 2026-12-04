import SwiftUI
import UIKit

/// Settings > Keyboard: the keyboards to choose from, each with a small picture of its keys.
/// A tap chooses one; the chosen one has a frame and a check mark.
struct KeyboardChoices: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ForEach(KeyboardLayout.allCases) { layout in
            let chosen = store.keyboardLayout == layout
            Button {
                store.keyboardLayout = layout
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(verbatim: layout.title)
                            .font(.body.weight(.semibold))
                            .foregroundColor(.primary)
                        Spacer()
                        if chosen {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(AppColors.accent)
                        }
                    }
                    Text(verbatim: layout.detail)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    KeyboardPreview(layout: layout)
                        .padding(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(chosen ? AppColors.accent : Color(white: 0.3), lineWidth: chosen ? 2 : 1)
                        )
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: layout.title))
            .accessibilityAddTraits(chosen ? [.isSelected] : [])
        }
    }
}

/// A small picture of a keyboard: its rows of keys. The kind with function keys shows both
/// of its pages, the letters with the Fn key marked and the function keys.
struct KeyboardPreview: View {
    var layout: KeyboardLayout

    private static let pad = UIDevice.current.userInterfaceIdiom == .pad

    private static func letters(_ text: String) -> [String] {
        return text.map { String($0) }
    }

    private static var systemRows: [[String]] {
        return [
            letters("qwertyuiop"),
            letters("asdfghjkl"),
            ["\u{21E7}"] + letters("zxcvbnm") + ["\u{232B}"],
            ["123", "space", "return"],
        ]
    }

    private static func ownRows(fn: Bool) -> [[String]] {
        var bottom = ["#+="]
        if fn { bottom.append("Fn") }
        bottom += ["\u{2190}", "\u{2191}", "space", "\u{2193}", "\u{2192}", "Enter"]
        return [
            letters("1234567890"),
            letters("qwertyuiop"),
            letters("asdfghjkl"),
            ["\u{21E7}"] + letters("zxcvbnm") + ["\u{232B}"],
            bottom,
        ]
    }

    private static var functionRows: [[String]] {
        func keys(_ range: ClosedRange<Int>) -> [String] { return range.map { "F\($0)" } }
        if pad {
            return [
                keys(1...12),
                keys(13...24),
                ["Tab", "BkTab", "FldExit", "Reset", "Attn", "SysRq", "Help", "PgUp", "PgDn"],
                ["ABC", "\u{2190}", "\u{2191}", "\u{2193}", "\u{2192}", "Enter"],
            ]
        }
        return [
            keys(1...6),
            keys(7...12),
            keys(13...18),
            keys(19...24),
            ["ABC", "Tab", "FldExit", "Reset", "PgUp", "PgDn", "Enter"],
        ]
    }

    var body: some View {
        switch layout {
        case .system:
            MiniBoard(rows: KeyboardPreview.systemRows, marked: [])
                .frame(maxWidth: 260)
        case .classic:
            MiniBoard(rows: KeyboardPreview.ownRows(fn: false), marked: [])
                .frame(maxWidth: 260)
        case .function:
            HStack(alignment: .top, spacing: 10) {
                MiniBoard(rows: KeyboardPreview.ownRows(fn: true), marked: ["Fn"])
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 30)
                MiniBoard(rows: KeyboardPreview.functionRows, marked: ["ABC"])
            }
        }
    }
}

/// Rows of small keys, every key of a row the same width.
private struct MiniBoard: View {
    var rows: [[String]]
    var marked: Set<String>

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 2) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, label in
                        Text(verbatim: label)
                            .font(.system(size: 7, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.4)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity, minHeight: 15)
                            .background(marked.contains(label) ? AppColors.accent.opacity(0.75) : Color(white: 0.27))
                            .cornerRadius(2)
                    }
                }
            }
        }
        .padding(4)
        .background(Color(white: 0.12))
        .cornerRadius(6)
        .accessibilityHidden(true)
    }
}
