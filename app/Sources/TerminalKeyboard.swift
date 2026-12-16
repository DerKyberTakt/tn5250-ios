import SwiftUI
import UIKit

/// The app's own keyboard, an option instead of the keyboard of iOS: lower, a number row
/// always there, the arrow keys, and nothing between a key and the terminal (no
/// autocorrect, no suggestions, no network). One layout of letters: English (US). Whoever
/// needs another language keeps the keyboard of iOS. The kind with function keys has an Fn
/// key: it slides the letters aside for F1 to F24, and ABC slides them back. On an iPhone on
/// its side the Fn key turns the number row into F13 to F24 above F1 to F12 instead, and
/// stands in the margin beside the keys where the display leaves one.
///
/// The keyboard stands at the foot of the session (KeyboardDock), not in the place of the
/// keyboard of iOS: the session decides when it shows and how tall it is, and nothing of
/// iOS is drawn around its keys. When the room changes (the device is turned, the function
/// rows come in), `copy` makes its successor and `onReplace` hands it to the dock.
final class TerminalKeyboard: UIView {
    /// The room a keyboard has: it follows the size classes of the session's view, never
    /// the kind of device.
    enum Shape {
        /// Tall and narrow: an iPhone upright, an iPad shared with another app.
        case upright
        /// Little height (an iPhone on its side): short keys, kept to the middle as the
        /// keyboard of iOS does.
        case side
        /// Tall and wide: an iPad.
        case roomy

        static func of(_ traits: UITraitCollection) -> Shape {
            if traits.verticalSizeClass == .compact { return .side }
            return traits.horizontalSizeClass == .regular ? .roomy : .upright
        }
    }

    /// The view that gets the characters.
    weak var target: UIKeyInput?
    /// Key actions of the terminal ("left", "enter", ...).
    var onAction: ((String) -> Void)?
    /// A function key: 1 to 24.
    var onPF: ((Int) -> Void)?
    /// This keyboard needs another height: here is its successor.
    var onReplace: ((TerminalKeyboard) -> Void)?
    /// Which of the app's keyboards this is (never `.system`).
    let kind: KeyboardLayout
    let shape: Shape
    /// The space under the keys that belongs to the system (the home indicator); only a
    /// keyboard on its side is told, the others have their height as it always was.
    let inset: CGFloat
    /// On its side: the number row gave way to F13 to F24 above F1 to F12.
    let functionRows: Bool
    /// The keys use the whole width of the view, not only its safe area: on the closed
    /// foldable iPhone they reach under the column the system keeps on the right, as the
    /// keys of iOS do.
    let spanning: Bool
    /// The keyboard that is on the screen (the layout test asks where its keys are).
    private(set) static weak var onScreen: TerminalKeyboard?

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

    private static let sideRow: CGFloat = 23
    private static let sideGap: CGFloat = 3
    private static let sideTop: CGFloat = 5
    /// On its side the keys are not spread over the whole width.
    private static let sideWidth: CGFloat = 700

    private var page = Page.letters
    private var shift = Shift.off
    private let rows = UIStackView()
    private let marginFn = UIButton(type: .system)
    private var repeatTimer: Timer?
    /// Twelve keys fit in a row.
    private var wide = false
    /// The Fn key stands in the margin left of the keys (beside the island or the notch).
    private var marginKey = false

    /// How many keyboards have their keys (the layout test watches that replaced ones give
    /// theirs up).
    private(set) static var alive = 0
    private var retired = false

    /// This keyboard was replaced. iOS takes a new height only with a new keyboard, and may
    /// keep the old one around: it gives up its keys and everything it points to, so that
    /// what stays is an empty view.
    func retire() {
        if retired { return }
        retired = true
        TerminalKeyboard.alive -= 1
        repeatTimer?.invalidate()
        repeatTimer = nil
        target = nil
        onAction = nil
        onPF = nil
        onReplace = nil
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        marginFn.removeFromSuperview()
    }

    /// Where the rows of keys stand in the window, while the keyboard is on the screen.
    var keysFrame: CGRect? {
        return window == nil ? nil : rows.convert(rows.bounds, to: nil)
    }

    /// The height of a keyboard at the foot of a session, above the space the system keeps
    /// at the bottom of the window.
    static func dockHeight(shape: Shape, functionRows: Bool) -> CGFloat {
        switch shape {
        case .roomy: return 266
        case .upright: return 222
        case .side: return height(shape: .side, inset: 0, functionRows: functionRows)
        }
    }

    static func height(shape: Shape, inset: CGFloat, functionRows: Bool) -> CGFloat {
        switch shape {
        case .roomy: return 286
        case .upright: return 256
        case .side:
            let count: CGFloat = functionRows ? 6 : 5
            return sideTop + count * sideRow + (count - 1) * sideGap + 4 + inset
        }
    }

    init(kind: KeyboardLayout = .classic, shape: Shape = .upright, inset: CGFloat = 0, functionRows: Bool = false,
         spanning: Bool = false) {
        let withRows = functionRows && shape == .side && kind == .function
        let below = shape == .side ? inset : 0
        self.kind = kind
        self.shape = shape
        self.inset = below
        self.functionRows = withRows
        self.spanning = spanning
        let height = TerminalKeyboard.height(shape: shape, inset: below, functionRows: withRows)
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: height))
        TerminalKeyboard.alive += 1
        autoresizingMask = [.flexibleWidth]
        // The colour of the key bar above it: bar and keyboard are one surface.
        backgroundColor = UIColor(white: 0.08, alpha: 1)
        clipsToBounds = true
        rows.axis = .vertical
        rows.spacing = shape == .roomy ? 8 : (shape == .side ? TerminalKeyboard.sideGap : 6)
        rows.distribution = .fillEqually
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        // The keys stay inside the safe area on both sides, in the middle of it.
        let safe = safeAreaLayoutGuide
        let across = spanning ? widthAnchor : safe.widthAnchor
        let middle = spanning ? centerXAnchor : safe.centerXAnchor
        let fill = rows.widthAnchor.constraint(equalTo: across, constant: -8)
        fill.priority = .defaultHigh
        var constraints = [
            rows.topAnchor.constraint(equalTo: topAnchor, constant: shape == .side ? TerminalKeyboard.sideTop : 6),
            rows.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4),
            rows.centerXAnchor.constraint(equalTo: middle),
            rows.widthAnchor.constraint(lessThanOrEqualTo: across, constant: -8),
            fill,
        ]
        if shape == .side {
            constraints.append(rows.widthAnchor.constraint(lessThanOrEqualToConstant: TerminalKeyboard.sideWidth))
        }
        NSLayoutConstraint.activate(constraints)

        marginFn.setTitle("Fn", for: .normal)
        marginFn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        marginFn.setTitleColor(.white, for: .normal)
        marginFn.layer.cornerRadius = 6
        marginFn.accessibilityLabel = "Function keys"
        marginFn.accessibilityIdentifier = "kb-Fn"
        marginFn.isHidden = true
        marginFn.addAction(UIAction { [weak self] _ in self?.tap(Key(label: "Fn", special: .fn)) }, for: .touchUpInside)
        addSubview(marginFn)

        // TN5250_UITEST_KEYBOARD=fnpage starts on the function keys (pictures in CI).
        if kind == .function && shape != .side && ProcessInfo.processInfo.environment["TN5250_UITEST_KEYBOARD"] == "fnpage" {
            page = .functions
        }
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        repeatTimer?.invalidate()
        if !retired { TerminalKeyboard.alive -= 1 }
    }

    /// The same keyboard for another room: turned on its side or back, the function rows in
    /// or out. The page and the shift go along; the function keys stay in front either way.
    func copy(shape nextShape: Shape? = nil, inset nextInset: CGFloat? = nil, functionRows nextRows: Bool? = nil) -> TerminalKeyboard {
        let to = nextShape ?? shape
        var withRows = nextRows ?? functionRows
        var nextPage = page
        if to == .side && shape != .side && page == .functions {
            withRows = true
            nextPage = .letters
        }
        if to != .side && shape == .side && functionRows {
            withRows = false
            nextPage = .functions
        }
        let next = TerminalKeyboard(kind: kind, shape: to, inset: nextInset ?? inset, functionRows: withRows,
                                    spanning: spanning)
        next.target = target
        next.onAction = onAction
        next.onPF = onPF
        next.onReplace = onReplace
        next.page = nextPage
        next.shift = shift
        next.rebuild()
        return next
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            TerminalKeyboard.onScreen = self
        } else if TerminalKeyboard.onScreen === self {
            TerminalKeyboard.onScreen = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        TestPulse.hit("keysLayout")
        let left = safeAreaInsets.left
        let room = bounds.width - left - safeAreaInsets.right
        let nowWide = room >= 600
        let nowMargin = shape == .side && kind == .function && left >= 40
        if nowWide != wide || nowMargin != marginKey {
            wide = nowWide
            marginKey = nowMargin
            rebuild()
        }
        marginFn.isHidden = !marginKey
        if marginKey {
            // Beside the two top rows: under the island, clear of the rounded corner below.
            marginFn.frame = CGRect(x: 8, y: TerminalKeyboard.sideTop, width: left - 12,
                                    height: TerminalKeyboard.sideRow * 2 + TerminalKeyboard.sideGap)
            marginFn.backgroundColor = functionRows ? UIColor(white: 0.62, alpha: 1) : UIColor(white: 0.22, alpha: 1)
        }
    }

    // MARK: layout

    private func chars(_ text: String) -> [Key] {
        return text.map { Key.char(String($0)) }
    }

    private func functionKeys(_ range: ClosedRange<Int>) -> [Key] {
        return range.map { Key(label: "F\($0)", pf: $0) }
    }

    /// The bottom row of the letters and the symbols: with an Fn key on the kind that has the
    /// function keys, unless that key stands in the margin.
    private func bottomRow() -> [Key] {
        var keys: [Key] = [Key(label: page == .letters ? "#+=" : "ABC", special: .layer, weight: 1.5)]
        let fnHere = kind == .function && !marginKey
        if fnHere {
            keys.append(Key(label: "Fn", special: .fn, weight: 1.3))
        }
        keys.append(Key(label: "\u{2190}", action: "left"))
        keys.append(Key(label: "\u{2191}", action: "up"))
        keys.append(Key(label: "space", special: .space, weight: fnHere ? 2.6 : 3.5))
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
            // On its side with Fn on: F13 to F24 and F1 to F12 where the numbers were, as on a
            // 122-key keyboard (the higher keys above).
            let top: [[Key]] = functionRows ? [functionKeys(13...24), functionKeys(1...12)] : [chars("1234567890")]
            return top + [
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
            // F13 to F24 above F1 to F12, as on a 5250 keyboard of 122 keys: two rows of
            // twelve where there is the width for it, four rows of six where there is not.
            let back = Key(label: "ABC", special: .abc, weight: 1.5)
            let enter = Key(label: "Enter", action: "enter", weight: 1.8)
            if wide {
                return [
                    functionKeys(13...24),
                    functionKeys(1...12),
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
                functionKeys(13...18),
                functionKeys(19...24),
                functionKeys(1...6),
                functionKeys(7...12),
                [
                    back, Key(label: "Tab", action: "tab"), Key(label: "FldExit", action: "fieldExit", weight: 1.4),
                    Key(label: "Reset", action: "reset"), Key(label: "PgUp", action: "pageUp"),
                    Key(label: "PgDn", action: "pageDown"), enter,
                ],
            ]
        }
    }

    private func rebuild() {
        if retired { return }
        TestPulse.hit("keysRebuild")
        for view in rows.arrangedSubviews {
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for keys in keyRows() {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = shape == .side ? 4 : 5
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
        let short = shape == .side
        // A word on a narrow key (the last row of the function keys on an iPhone) is smaller.
        let word: CGFloat = short ? 14 : (!wide && page == .functions && key.label.count > 3 ? 13 : 16)
        button.titleLabel?.font = UIFont.systemFont(ofSize: plain ? (short ? 17 : 21) : (function ? (short ? 14 : 18) : word), weight: function ? .medium : .regular)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.6
        button.setTitleColor(.white, for: .normal)
        let active = (key.special == .shift && shift != .off) || (key.special == .fn && functionRows)
        button.backgroundColor = active ? UIColor(white: 0.62, alpha: 1) : UIColor(white: plain || function ? 0.36 : 0.22, alpha: 1)
        button.layer.cornerRadius = short ? 5 : 6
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
            if shape == .side {
                // The number row becomes the two rows of function keys, or comes back.
                page = .letters
                onReplace?(copy(functionRows: !functionRows))
            } else {
                slide(to: .functions)
            }
        case .abc:
            slide(to: .letters)
        default:
            break
        }
    }

    private func startRepeat() {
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

/// Takes what a keyboard types to the session.
final class KeyboardSink: NSObject, UIKeyInput {
    weak var model: TerminalModel?

    var hasText: Bool { return true }

    func insertText(_ text: String) {
        model?.type(text)
    }

    func deleteBackward() {
        model?.press("backspace")
    }
}

/// Holds the app's keyboard at the foot of a session: one keyboard at a time, exchanged for
/// its successor when the room or the kind changes, or its function rows come and go.
final class KeyboardDockView: UIView {
    private var board: TerminalKeyboard?
    private let sink = KeyboardSink()
    private weak var model: TerminalModel?
    /// The keyboard on show has the two rows of function keys (it is taller then).
    var onRows: ((Bool) -> Void)?

    func show(kind: KeyboardLayout, shape: TerminalKeyboard.Shape, spanning: Bool, model: TerminalModel) {
        self.model = model
        sink.model = model
        if let now = board, now.kind == kind, now.shape == shape, now.spanning == spanning { return }
        if let now = board, now.kind == kind, now.spanning == spanning {
            // The same keyboard for another room: its page and its shift go along.
            install(now.copy(shape: shape, inset: 0))
        } else {
            install(TerminalKeyboard(kind: kind, shape: shape, spanning: spanning))
        }
    }

    private func install(_ next: TerminalKeyboard) {
        let old = board
        board = next
        next.target = sink
        next.onAction = { [weak self] action in self?.model?.press(action) }
        next.onPF = { [weak self] number in self?.model?.pressPF(number) }
        next.onReplace = { [weak self] successor in self?.install(successor) }
        next.translatesAutoresizingMaskIntoConstraints = false
        addSubview(next)
        NSLayoutConstraint.activate([
            next.leadingAnchor.constraint(equalTo: leadingAnchor),
            next.trailingAnchor.constraint(equalTo: trailingAnchor),
            next.topAnchor.constraint(equalTo: topAnchor),
            next.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        old?.removeFromSuperview()
        old?.retire()
        let rows = next.functionRows
        DispatchQueue.main.async { [weak self] in self?.onRows?(rows) }
    }
}

/// The app's keyboard as a part of a session (SwiftUI wrapper of the dock).
struct KeyboardDock: UIViewRepresentable {
    let model: TerminalModel
    let kind: KeyboardLayout
    let shape: TerminalKeyboard.Shape
    var spanning = false
    /// The keyboard has its two rows of function keys: the session gives it the height.
    @Binding var functionRows: Bool

    func makeUIView(context: Context) -> KeyboardDockView {
        return KeyboardDockView(frame: .zero)
    }

    func updateUIView(_ view: KeyboardDockView, context: Context) {
        let rows = $functionRows
        view.onRows = { now in
            if rows.wrappedValue != now { rows.wrappedValue = now }
        }
        view.show(kind: kind, shape: shape, spanning: spanning, model: model)
    }
}
