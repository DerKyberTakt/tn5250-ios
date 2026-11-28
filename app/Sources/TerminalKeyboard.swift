import UIKit

/// The app's own keyboard, an option instead of the keyboard of iOS: lower, a number row
/// always there, the arrow keys, and nothing between a key and the terminal (no
/// autocorrect, no suggestions, no network). One layout: English (US). Whoever needs
/// another language keeps the keyboard of iOS.
final class TerminalKeyboard: UIInputView, UIInputViewAudioFeedback {
    /// The view that gets the characters.
    weak var target: UIKeyInput?
    /// Key actions of the terminal ("left", "enter", ...).
    var onAction: ((String) -> Void)?

    private enum Page { case letters, symbols }
    private enum Shift { case off, once, locked }
    private enum Special { case shift, backspace, layer, space }

    private struct Key {
        var label: String
        var output: String?
        var action: String?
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

    var enableInputClicksWhenVisible: Bool { return true }

    init() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: pad ? 286 : 256), inputViewStyle: .keyboard)
        autoresizingMask = [.flexibleWidth]
        allowsSelfSizing = false
        rows.axis = .vertical
        rows.spacing = pad ? 8 : 6
        rows.distribution = .fillEqually
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 4),
            rows.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -4),
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            rows.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -4),
        ])
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { repeatTimer?.invalidate() }

    // MARK: layout

    private func chars(_ text: String) -> [Key] {
        return text.map { Key.char(String($0)) }
    }

    private func layout() -> [[Key]] {
        let bottom: [Key] = [
            Key(label: page == .letters ? "#+=" : "ABC", special: .layer, weight: 1.5),
            Key(label: "\u{2190}", action: "left"),
            Key(label: "\u{2191}", action: "up"),
            Key(label: "space", special: .space, weight: 3.5),
            Key(label: "\u{2193}", action: "down"),
            Key(label: "\u{2192}", action: "right"),
            Key(label: "Enter", action: "enter", weight: 1.8),
        ]
        let backspace = Key(label: "\u{232B}", special: .backspace, weight: 1.5)
        switch page {
        case .letters:
            let shiftLabel = shift == .locked ? "\u{21EA}" : "\u{21E7}"
            return [
                chars("1234567890"),
                chars("qwertyuiop"),
                [Key.gap(0.5)] + chars("asdfghjkl") + [Key.gap(0.5)],
                [Key(label: shiftLabel, special: .shift, weight: 1.5)] + chars("zxcvbnm") + [backspace],
                bottom,
            ]
        case .symbols:
            return [
                chars("!@#$%^&*()"),
                chars("-_=+[]{}\\|"),
                chars(";:'\",./?<>"),
                // The last three are host characters a US keyboard has no key for.
                [Key.gap(1.5)] + chars("`~\u{00AC}\u{00A2}\u{00A6}") + [Key.gap(2)] + [backspace],
                bottom,
            ]
        }
    }

    private func rebuild() {
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for keys in layout() {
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
        button.titleLabel?.font = UIFont.systemFont(ofSize: plain ? 21 : 16, weight: .regular)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.setTitleColor(.white, for: .normal)
        let active = key.special == .shift && shift != .off
        button.backgroundColor = active ? UIColor(white: 0.62, alpha: 1) : UIColor(white: plain ? 0.36 : 0.22, alpha: 1)
        button.layer.cornerRadius = 6
        button.accessibilityLabel = key.special == .backspace ? "Delete" : (key.special == .shift ? "Shift" : key.label)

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
