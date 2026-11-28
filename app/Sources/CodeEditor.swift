import Mobile
import SwiftUI
import UIKit

/// The colours of source text outside the 5250 screen: the same families SEU is coloured
/// with (see core/mobile/highlight.go for the kinds).
enum SourceColors {
    static let plain = UIColor(white: 0.90, alpha: 1)
    private static let comment = UIColor(red: 0.47, green: 0.62, blue: 1.00, alpha: 1)
    private static let keyword = UIColor(red: 0.30, green: 0.86, blue: 0.86, alpha: 1)
    private static let builtin = UIColor(red: 1.00, green: 0.56, blue: 0.82, alpha: 1)
    private static let string = UIColor(red: 0.96, green: 0.86, blue: 0.42, alpha: 1)
    private static let number = UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1)
    private static let indicator = UIColor(red: 1.00, green: 0.45, blue: 0.42, alpha: 1)

    /// The colour of a token kind; nil is plain text.
    static func color(_ kind: UInt8) -> UIColor? {
        switch kind {
        case 1, 10: return comment
        case 2: return keyword
        case 3, 6: return builtin
        case 4: return string
        case 5, 7, 9, 11: return number
        case 8: return indicator
        default: return nil
        }
    }

    /// The language a file is coloured as, "" for a file that is shown plain.
    static func language(of path: String) -> String {
        return MobileSourceLanguage(path)
    }

    /// One kind for each UTF-16 unit of the text; nil when the language is not known.
    static func tokens(of text: String, language: String) -> Data? {
        if language.isEmpty || text.isEmpty { return nil }
        return MobileHighlightText(language, text)
    }

    /// Colours a text that already has its plain colour.
    static func apply(_ tokens: Data, to text: NSMutableAttributedString) {
        let length = min(tokens.count, text.length)
        if length == 0 { return }
        let kinds = [UInt8](tokens)
        var start = 0
        while start < length {
            let kind = kinds[start]
            var end = start + 1
            while end < length && kinds[end] == kind { end += 1 }
            if let color = color(kind) {
                text.addAttribute(.foregroundColor, value: color, range: NSRange(location: start, length: end - start))
            }
            start = end
        }
    }
}

/// The kinds of a text line by line, for a view that draws one line at a time.
final class LineColors {
    private let kinds: [UInt8]
    private var starts: [Int] = []

    /// lines are the lines as they are drawn; nil when the language is not known.
    init?(lines: [String], language: String) {
        guard let tokens = SourceColors.tokens(of: lines.joined(separator: "\n"), language: language) else { return nil }
        kinds = [UInt8](tokens)
        var at = 0
        starts.reserveCapacity(lines.count)
        for line in lines {
            starts.append(at)
            at += line.utf16.count + 1
        }
    }

    /// A line with its colours.
    func text(_ line: String, at index: Int) -> AttributedString {
        let units = Array(line.utf16)
        guard index < starts.count, !units.isEmpty else { return AttributedString(line) }
        let base = starts[index]
        var out = AttributedString()
        var start = 0
        while start < units.count {
            let kind: UInt8 = base + start < kinds.count ? kinds[base + start] : 0
            var end = start + 1
            while end < units.count && (base + end < kinds.count ? kinds[base + end] : 0) == kind { end += 1 }
            var part = AttributedString(String(decoding: units[start..<end], as: UTF16.self))
            if let color = SourceColors.color(kind) {
                part.swiftUI.foregroundColor = Color(color)
            }
            out.append(part)
            start = end
        }
        return out
    }
}

/// What the screen around an editor can ask of it.
final class CodeEditorProxy {
    fileprivate weak var view: UITextView?

    /// Puts the keyboard away.
    func endEditing() {
        view?.resignFirstResponder()
    }

    /// The text that is selected, "" without a selection.
    var selectedText: String {
        guard let view = view else { return "" }
        let range = view.selectedRange
        let text = (view.text ?? "") as NSString
        if range.length == 0 || range.location + range.length > text.length { return "" }
        return text.substring(with: range)
    }

    /// The line the cursor is in, counted from 0.
    var cursorLine: Int {
        guard let view = view else { return 0 }
        let text = (view.text ?? "") as NSString
        let head = text.substring(to: min(max(view.selectedRange.location, 0), text.length))
        var line = 0
        for unit in head.utf16 where unit == 10 { line += 1 }
        return line
    }
}

/// A text view for source text: coloured by language, with no spelling help, no smart
/// quotes and no suggestions, and an optional row of keys on top of the keyboard.
struct CodeEditor: UIViewRepresentable {
    @Binding var text: String
    /// "sql", "rpg", "cl", "dds", "c", or "" for plain text.
    var language = ""
    var fontSize: CGFloat = 15
    var monospaced = true
    /// Keys for the row on the keyboard; none without any.
    var keys: [String] = []
    var proxy: CodeEditorProxy?
    /// The editor took the keyboard (true) or gave it back.
    var onFocus: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        return Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = UIColor(white: 0.10, alpha: 1)
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        if #available(iOS 17.0, *) {
            view.inlinePredictionType = .no
        }
        view.keyboardAppearance = .dark
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.indicatorStyle = .white
        view.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        if !keys.isEmpty {
            view.inputAccessoryView = context.coordinator.keyRow(keys)
        }
        context.coordinator.view = view
        proxy?.view = view
        context.coordinator.set(text, in: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        proxy?.view = view
        if (view.text ?? "") != text {
            coordinator.set(text, in: view)
        } else if coordinator.fontSize != fontSize || coordinator.language != language || coordinator.monospaced != monospaced {
            coordinator.style(view)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditor
        weak var view: UITextView?
        var fontSize: CGFloat = 0
        var language = ""
        var monospaced = true
        private var pending: DispatchWorkItem?
        /// A longer text is not coloured while it is typed in: every key would cost too much.
        private static let colourLimit = 300_000
        /// Up to this length the colours follow every key at once.
        private static let instantLimit = 20_000

        init(_ parent: CodeEditor) {
            self.parent = parent
        }

        /// Puts a text into the view that did not come from its keys.
        func set(_ text: String, in view: UITextView) {
            pending?.cancel()
            view.text = text
            style(view)
        }

        /// Gives the whole text its type and its colours.
        func style(_ view: UITextView) {
            fontSize = parent.fontSize
            language = parent.language
            monospaced = parent.monospaced
            let font = monospaced ? UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                                  : UIFont.systemFont(ofSize: fontSize)
            let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: SourceColors.plain]
            view.typingAttributes = base
            // Text that is still being composed (an accent, an input method) is left alone.
            if view.markedTextRange != nil { return }
            let storage = view.textStorage
            storage.beginEditing()
            storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
            if storage.length <= Coordinator.colourLimit,
               let tokens = SourceColors.tokens(of: storage.string, language: language) {
                SourceColors.apply(tokens, to: storage)
            }
            storage.endEditing()
        }

        func textViewDidChange(_ textView: UITextView) {
            let text = textView.text ?? ""
            if parent.text != text { parent.text = text }
            pending?.cancel()
            if textView.textStorage.length <= Coordinator.instantLimit {
                style(textView)
                return
            }
            let work = DispatchWorkItem { [weak self, weak textView] in
                if let view = textView { self?.style(view) }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            DispatchQueue.main.async { self.parent.onFocus(true) }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            DispatchQueue.main.async { self.parent.onFocus(false) }
        }

        // MARK: the row of keys on the keyboard

        func keyRow(_ keys: [String]) -> UIView {
            let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
            bar.autoresizingMask = [.flexibleWidth]
            let scroll = UIScrollView()
            scroll.showsHorizontalScrollIndicator = false
            scroll.translatesAutoresizingMaskIntoConstraints = false
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            for key in keys {
                stack.addArrangedSubview(keyButton(key))
            }
            scroll.addSubview(stack)
            let hide = UIButton(type: .system)
            hide.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
            hide.tintColor = .white
            hide.accessibilityLabel = "Hide the keyboard"
            hide.addTarget(self, action: #selector(hideKeyboard), for: .touchUpInside)
            hide.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(scroll)
            bar.addSubview(hide)
            NSLayoutConstraint.activate([
                hide.trailingAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.trailingAnchor, constant: -6),
                hide.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                hide.widthAnchor.constraint(equalToConstant: 44),
                hide.heightAnchor.constraint(equalToConstant: 38),
                scroll.leadingAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.leadingAnchor, constant: 6),
                scroll.trailingAnchor.constraint(equalTo: hide.leadingAnchor, constant: -4),
                scroll.topAnchor.constraint(equalTo: bar.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -4),
                stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -8),
            ])
            return bar
        }

        private func keyButton(_ title: String) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .medium)
            button.setTitleColor(.white, for: .normal)
            button.backgroundColor = UIColor(white: 0.34, alpha: 1)
            button.layer.cornerRadius = 6
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: title.count > 1 ? 54 : 40).isActive = true
            button.addTarget(self, action: #selector(keyTapped(_:)), for: .touchUpInside)
            return button
        }

        @objc private func keyTapped(_ sender: UIButton) {
            guard let view = view, let key = sender.currentTitle else { return }
            Haptics.key()
            switch key {
            case "Tab":
                view.insertText("    ")
            case "\u{2190}":
                move(view, by: -1)
                return
            case "\u{2192}":
                move(view, by: 1)
                return
            default:
                view.insertText(key)
            }
            textViewDidChange(view)
        }

        private func move(_ view: UITextView, by step: Int) {
            let length = ((view.text ?? "") as NSString).length
            let at = min(max(view.selectedRange.location + step, 0), length)
            view.selectedRange = NSRange(location: at, length: 0)
        }

        @objc private func hideKeyboard() {
            view?.resignFirstResponder()
        }
    }
}
