import UIKit

/// The app's own keyboard, an option instead of the keyboard of iOS: lower, a number row
/// always there, the arrow keys, and nothing between a key and the terminal (no
/// autocorrect, no suggestions, no network). One layout of letters: English (US). Whoever
/// needs another language keeps the keyboard of iOS. The kind with function keys has an Fn
/// key: it slides the letters aside for F1 to F24, and ABC slides them back.
final class TerminalKeyboard: UIInputView, UIInputViewAudioFeedback {
    /// The view that gets the characters.
    weak var target: UIKeyInput?
    /// Key actions of the terminal ("left", "enter", ...).
    var onAction: ((String) -> Void)?
    /// A function key of the Fn page: 1 to 24.
    var onPF: ((Int) -> Void)?
    /// Which of the app's keyboards this is (never `.system`).
    let kind: KeyboardLayout
    /// Made for an iPhone on its side: lower, so the screen keeps some rows.
    let short: Bool

    /// An iPhone held on its side.
    static var onItsSide: Bool {
        let screen = UIScreen.main.bounds
        return UIDevice.current.userInterfaceIdiom == .phone && screen.width > screen.height
    }

    private enum Page { case letters, symbols, functions }
    private enum Shift { case off, once, locked }
    private enum Special { case shift, backspace, layer, space, fn, abc }

    private struct Key {
        var label: String
        var output: String?
        var action: String?
        var pf: Int?
        var special: Special?
        var weight: CGFloat = 1
        var spacer = false

        static func char(_ c: String) -> Key { return Key(label: c, output: c) }
        static func gap(_ weight: CGFloat) -> Key { return Key(label: "", weight: weight, spacer: true) }
    }

    private var page = Page.letters
    private var shift = Shift.off
    private let rows = UIStackView()
    private var repeatTimer: Timer?
    private let pad = UIDevice.current.userInterfaceIdiom == .pad

    var enableInputClicksWhenVisible: Bool { return true }

    init(kind: KeyboardLayout = .classic) {
        self.kind = kind
        let tall = UIDevice.current.userInterfaceIdiom == .pad
        let side = TerminalKeyboard.onItsSide
        short = side
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: tall ? 286 : (side ? 184 : 256)), inputViewStyle: .keyboard)
        autoresizingMask = [.flexibleWidth]
        allowsSelfSizing = false
        clipsToBounds = true
        rows.axis = .vertical
        rows.spacing = pad ? 8 : (short ? 4 : 6)
        rows.distribution = .fillEqually
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            rows.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            rows.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -4),
        ])
        // TN5250_UITEST_KEYBOARD=fnpage starts on the function keys (pictures in CI).
        if kind == .function && ProcessInfo.processInfo.environment["TN5250_UITEST_KEYBOARD"] == "fnpage" {
            page = .functions
        }
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { repeatTimer?.invalidate() }

    // MARK: layout

    private func chars(_ text: String) -> [Key] {
        return text.map { Key.char(String($0)) }
    }

    private func functionKeys(_ range: ClosedRange<Int>) -> [Key] {
        return range.map { Key(label: "F\($0)", pf: $0) }
    }

    /// The bottom row of the letters and the symbols: with an Fn key on the kind that has the
    /// function keys.
    private func bottomRow() -> [Key] {
        var keys: [Key] = [Key(label: page == .letters ? "#+=" : "ABC", special: .layer, weight: 1.5)]
        if kind == .function {
            keys.append(Key(label: "Fn", special: .fn, weight: 1.3))
        }
        keys.append(Key(label: "\u{2190}", action: "left"))
        keys.append(Key(label: "\u{2191}", action: "up"))
        keys.append(Key(label: "space", special: .space, weight: kind == .function ? 2.6 : 3.5))
        keys.append(Key(label: "\u{2193}", action: "down"))
        keys.append(Key(label: "\u{2192}", action: "right"))
        keys.append(Key(label: "Enter", action: "enter", weight: 1.8))
        return keys
    }

    private func keyRows() -> [[Key]] {
        let backspace = Key(label: "\u{232B}", special: .backspace, weight: 1.5)
        switch page {
        case .letters:
            let shiftLabel = shift == .locked ? "\u{21EA}" : "\u{21E7}"
            return [
                chars("1234567890"),
                chars("qwertyuiop"),
                [Key.gap(0.5)] + chars("asdfghjkl") + [Key.gap(0.5)],
                [Key(label: shiftLabel, special: .shift, weight: 1.5)] + chars("zxcvbnm") + [backspace],
                bottomRow(),
            ]
        case .symbols:
            return [
                chars("!@#$%^&*()"),
                chars("-_=+[]{}\\|"),
                chars(";:'\",./?<>"),
                // The last three are host characters a US keyboard has no key for.
                [Key.gap(1.5)] + chars("`~\u{00AC}\u{00A2}\u{00A6}") + [Key.gap(2)] + [backspace],
                bottomRow(),
            ]
        case .functions:
            // F1 to F12, then F13 to F24, as on a 5250 keyboard: two rows of twelve where
            // there is the width for it, four rows of six on an iPhone.
            let back = Key(label: "ABC", special: .abc, weight: 1.5)
            let enter = Key(label: "Enter", action: "enter", weight: 1.8)
            if pad {
                return [
                    functionKeys(1...12),
                    functionKeys(13...24),
                    [
                        Key(label: "Tab", action: "tab"), Key(label: "BkTab", action: "backtab"),
                        Key(label: "FldExit", action: "fieldExit"), Key(label: "Reset", action: "reset"),
                        Key(label: "Attn", action: "attn"), Key(label: "SysRq", action: "sysreq"),
                        Key(label: "Help", action: "help"), Key(label: "PgUp", action: "pageUp"),
                        Key(label: "PgDn", action: "pageDown"),
                    ],
                    [
                        back, Key(label: "\u{2190}", action: "left"), Key(label: "\u{2191}", action: "up"),
                        Key(label: "\u{2193}", action: "down"), Key(label: "\u{2192}", action: "right"), enter,
                    ],
                ]
            }
            return [
                functionKeys(1...6),
                functionKeys(7...12),
                functionKeys(13...18),
                functionKeys(19...24),
                [
                    back, Key(label: "Tab", action: "tab"), Key(label: "FldExit", action: "fieldExit", weight: 1.4),
                    Key(label: "Reset", action: "reset"), Key(label: "PgUp", action: "pageUp"),
                    Key(label: "PgDn", action: "pageDown"), enter,
                ],
            ]
        }
    }

    private func rebuild() {
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for keys in keyRows() {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 5
            row.distribution = .fill
            var unit: UIView?
            var unitWeight: CGFloat = 1
            for key in keys {
                let view: UIView = key.spacer ? UIView() : button(for: key)
                row.addArrangedSubview(view)
                if let first = unit {
                    // Every key is as wide as the first one times the ratio of their weights.
                    view.widthAnchor.constraint(equalTo: first.widthAnchor, multiplier: key.weight / unitWeight).isActive = true
                } else {
                    unit = view
                    unitWeight = key.weight
                }
            }
            rows.addArrangedSubview(row)
        }
    }

    private func button(for key: Key) -> UIButton {
        let button = UIButton(type: .system)
        var title = key.label
        if key.output != nil && page == .letters && shift != .off {
            title = title.uppercased()
        }
        button.setTitle(title, for: .normal)
        let plain = key.output != nil || key.special == .space
        let function = key.pf != nil
        // A word on a narrow key (the last row of the function keys on an iPhone) is smaller.
        let word: CGFloat = !pad && page == .functions && key.label.count > 3 ? 13 : 16
        button.titleLabel?.font = UIFont.systemFont(ofSize: plain ? (short ? 18 : 21) : (function ? (short ? 16 : 18) : word), weight: function ? .medium : .regular)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.6
        button.setTitleColor(.white, for: .normal)
        let active = key.special == .shift && shift != .off
        button.backgroundColor = active ? UIColor(white: 0.62, alpha: 1) : UIColor(white: plain || function ? 0.36 : 0.22, alpha: 1)
        button.layer.cornerRadius = 6
        button.accessibilityIdentifier = "kb-" + key.label
        switch key.special {
        case .backspace: button.accessibilityLabel = "Delete"
        case .shift: button.accessibilityLabel = "Shift"
        case .fn: button.accessibilityLabel = "Function keys"
        case .abc: button.accessibilityLabel = "Letters"
        default: button.accessibilityLabel = key.label
        }

        if key.special == .backspace {
            // Held down, the key repeats.
            button.addAction(UIAction { [weak self] _ in self?.startRepeat() }, for: .touchDown)
            let stop = UIAction { [weak self] _ in self?.stopRepeat() }
            button.addAction(stop, for: .touchUpInside)
            button.addAction(stop, for: .touchUpOutside)
            button.addAction(stop, for: .touchCancel)
        } else {
            button.addAction(UIAction { [weak self] _ in self?.tap(key) }, for: .touchUpInside)
        }
        return button
    }

    /// The function keys come in from the right and leave to the right: the letters are
    /// pushed aside, as the Fn key asks.
    private func slide(to next: Page) {
        let forward = next == .functions
        page = next
        let move = CATransition()
        move.type = .push
        move.subtype = forward ? .fromRight : .fromLeft
        move.duration = 0.22
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        rows.layer.add(move, forKey: "page")
        rebuild()
    }

    // MARK: keys

    private func tap(_ key: Key) {
        UIDevice.current.playInputClick()
        Haptics.key()
        if let output = key.output {
            let upper = page == .letters && shift != .off
            target?.insertText(upper ? output.uppercased() : output)
            if shift == .once {
                shift = .off
                rebuild()
            }
            return
        }
        if let number = key.pf {
            onPF?(number)
            return
        }
        if let action = key.action {
            onAction?(action)
            return
        }
        switch key.special {
        case .space:
            target?.insertText(" ")
        case .shift:
            // off -> the next letter -> locked -> off
            switch shift {
            case .off: shift = .once
            case .once: shift = .locked
            case .locked: shift = .off
            }
            rebuild()
        case .layer:
            page = page == .letters ? .symbols : .letters
            rebuild()
        case .fn:
            slide(to: .functions)
        case .abc:
            slide(to: .letters)
        default:
            break
        }
    }

    private func startRepeat() {
        UIDevice.current.playInputClick()
        Haptics.key()
        target?.deleteBackward()
        repeatTimer?.invalidate()
        var ticks = 0
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
            ticks += 1
            if ticks > 4 { // after about half a second
                self?.target?.deleteBackward()
            }
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
