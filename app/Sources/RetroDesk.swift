import SwiftUI
import UIKit

// MARK: when the desk is shown

/// When a session is shown as the old desk: the screen in its beige case above, the keyboard
/// of a 5250 display station below.
enum DeskMode: String, Codable, CaseIterable, Identifiable {
    case off
    /// A foldable iPhone that is partly open with the fold lying across: the screen stands on
    /// the upper half, the keyboard lies on the lower one.
    case halfOpen
    case always

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .halfOpen: return "When the iPhone is half open"
        case .always: return "Always"
        }
    }
}

/// Where the fold of a foldable iPhone crosses the window while the device is partly open.
final class DeskPosture: ObservableObject {
    /// The fold in the coordinates of the window; nil on a device without one, and while the
    /// device is fully open.
    @Published var fold: CGRect?
    /// The width of the column the system keeps free on the right of the window (the closed
    /// foldable iPhone has its clock and its camera there); 0 where there is none.
    @Published var column: CGFloat = 0
    /// The size of the window, in points.
    @Published var window = CGSize.zero

    /// The window has that column and is upright: the status line and the keys of a session
    /// reach across under it (below the clock it is free), and it takes the colour of the
    /// screen. An iPhone on its side has its camera at the side too, but little height.
    func sideColumn(tall: Bool) -> Bool {
        return tall && column >= 50
    }

    /// TN5250_UITEST_RETRO shows the desk on any device (pictures in CI).
    static let forced = ProcessInfo.processInfo.environment["TN5250_UITEST_RETRO"] != nil

    /// The fold lies across the window: the device stands like a small laptop.
    var across: CGRect? {
        guard let fold = fold, fold.width > fold.height else { return nil }
        return fold
    }

    /// A session is shown as the desk. Never where there is little height (an iPhone on its
    /// side): half of that is no room for a screen.
    func deskOn(_ mode: DeskMode, low: Bool) -> Bool {
        if low { return false }
        if DeskPosture.forced { return true }
        switch mode {
        case .off: return false
        case .always: return true
        case .halfOpen: return across != nil
        }
    }

    /// How the area of a session is divided: the height of the part with the screen, and of the
    /// strip that stays empty between the two parts (the fold). Without a fold the keyboard
    /// gets the height it needs, at most half, and the screen the rest.
    static func cut(fold: CGRect?, area: CGRect, keyboard: CGFloat) -> (top: CGFloat, gap: CGFloat) {
        let quarter = area.height * 0.25
        if let fold = fold, fold.minY > area.minY + quarter, fold.maxY < area.maxY - quarter {
            return (fold.minY - area.minY, fold.height)
        }
        let below = min(area.height * 0.5, keyboard)
        return ((area.height - below).rounded(), 0)
    }
}

/// Reads the fold from the system and hands it to the posture. Nothing is drawn.
struct FoldProbe: UIViewRepresentable {
    let posture: DeskPosture

    func makeUIView(context: Context) -> FoldProbeView {
        let view = FoldProbeView(frame: .zero)
        view.posture = posture
        return view
    }

    func updateUIView(_ view: FoldProbeView, context: Context) {
        view.posture = posture
    }
}

final class FoldProbeView: UIView {
    weak var posture: DeskPosture?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override class var requiresConstraintBasedLayout: Bool { return true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsUpdateConstraints()
    }

    /// The system runs this again when a region that was read here changes (Apple: "UIKit
    /// tracks the regions you read in updateConstraints() and runs it again when they change").
    override func updateConstraints() {
        read()
        super.updateConstraints()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        read()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        read()
    }

    private func read() {
        guard let window = window else { return }
        TestPulse.hit("fold")
        var found: CGRect?
        if #available(iOS 27.1, *) {
            // Active only while the device is partly open; its frame is in this view's
            // coordinates and holds the margins that keep content clear of the fold.
            for region in reservedRegions(kind: .division) where region.isActive {
                found = convert(region.frame, to: nil)
            }
        }
        let insets = window.safeAreaInsets
        let side = insets.left < 1 ? insets.right : 0
        let size = window.bounds.size
        if found == posture?.fold && side == posture?.column && size == posture?.window { return }
        let next = found
        DispatchQueue.main.async { [weak self] in
            guard let posture = self?.posture else { return }
            if posture.fold != next { posture.fold = next }
            if posture.column != side { posture.column = side }
            if posture.window != size { posture.window = size }
        }
    }
}

// MARK: the look

/// The beige of the old cases and their keys.
enum RetroColors {
    static let caseLight = Color(red: 0.88, green: 0.85, blue: 0.76)
    static let caseDark = Color(red: 0.78, green: 0.74, blue: 0.64)
    static let caseEdge = Color(red: 0.58, green: 0.55, blue: 0.46)
    static let keyPearl = Color(red: 0.94, green: 0.92, blue: 0.85)
    static let keyGrey = Color(red: 0.71, green: 0.69, blue: 0.62)
    static let keyHeld = Color(red: 0.52, green: 0.50, blue: 0.44)
    static let legend = Color(red: 0.16, green: 0.16, blue: 0.15)
    /// The dark plate the keys stand on, and the recess around the tube.
    static let well = Color(red: 0.17, green: 0.16, blue: 0.14)
    static let desk = Color(red: 0.09, green: 0.08, blue: 0.07)
}

/// The lines of a picture tube, light enough to read through, a darker rim and a little
/// light on the glass. Nothing moves.
struct Scanlines: View {
    var body: some View {
        GeometryReader { geo in
            let reach = max(geo.size.width, geo.size.height)
            ZStack {
                Canvas { context, size in
                    var lines = Path()
                    var y: CGFloat = 0
                    while y < size.height {
                        lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                        y += 3
                    }
                    context.fill(lines, with: .color(Color.black.opacity(0.17)))
                }
                RadialGradient(gradient: Gradient(colors: [Color.clear, Color.black.opacity(0.30)]),
                               center: .center, startRadius: reach * 0.36, endRadius: reach * 0.78)
                LinearGradient(colors: [Color.white.opacity(0.06), Color.clear], startPoint: .top, endPoint: .center)
            }
        }
    }
}

/// A screen in the case of an old monitor: the tube in its dark recess, and under it a strip
/// for the lamp, the name plate and the switches.
struct RetroMonitor<Screen: View, Controls: View>: View {
    private let glass: Color
    private let screen: Screen
    private let controls: Controls

    init(glass: Color, @ViewBuilder screen: () -> Screen, @ViewBuilder controls: () -> Controls) {
        self.glass = glass
        self.screen = screen()
        self.controls = controls()
    }

    var body: some View {
        let tube = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let shell = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            screen
                // The corners of the tube are round: the first and the last cell stay clear.
                .padding(5)
                .background(glass)
                .overlay(Scanlines().allowsHitTesting(false))
                .clipShape(tube)
                .overlay(tube.strokeBorder(Color.black.opacity(0.6), lineWidth: 2).allowsHitTesting(false))
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(RetroColors.well))
                .padding(.horizontal, 12)
                .padding(.top, 10)
            controls
                .padding(.horizontal, 16)
                .frame(height: 38)
        }
        .background(LinearGradient(colors: [RetroColors.caseLight, RetroColors.caseDark], startPoint: .top, endPoint: .bottom))
        .clipShape(shell)
        .overlay(shell.strokeBorder(RetroColors.caseEdge, lineWidth: 1).allowsHitTesting(false))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }
}

/// The name plate on the monitor and on the keyboard.
struct DeskPlate: View {
    var body: some View {
        Text(verbatim: "TN5250")
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundColor(Color(white: 0.86))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color(white: 0.24)))
            .accessibilityHidden(true)
    }
}

/// How a switch under the screen looks: a word or a symbol on a small beige key.
struct DeskSwitchFace: View {
    var title = ""
    var symbol = ""
    var lit = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Group {
            if symbol.isEmpty {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
            }
        }
        .foregroundColor(RetroColors.legend)
        .padding(.horizontal, 8)
        .frame(minWidth: 32)
        .frame(height: 28)
        .background(shape.fill(lit ? RetroColors.keyPearl : RetroColors.keyGrey))
        .overlay(shape.strokeBorder(Color.black.opacity(0.3), lineWidth: 1))
    }
}

/// A switch under the screen of the desk.
struct DeskSwitch: View {
    var title = ""
    var symbol = ""
    var lit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DeskSwitchFace(title: title, symbol: symbol, lit: lit)
        }
        .accessibilityIdentifier("desk-switch-" + (symbol.isEmpty ? title : symbol))
    }
}

// MARK: the keyboard

private enum DeskSpecial { case shift, lock, space, find, scan }

/// One key of the desk's keyboard. The width is in keys: 1 is a letter.
private struct DeskKey {
    var label: String
    /// The character the key types, and the one with Shift.
    var output: String?
    var shifted: String?
    /// The action of the terminal the key presses, and the one with Shift.
    var action: String?
    var shiftAction: String?
    var shiftLabel: String?
    var pf: Int?
    var special: DeskSpecial?
    var weight: CGFloat = 1
    var grey = false
    var spacer = false
    /// Held down, the key repeats.
    var repeats = false

    static func letter(_ c: String) -> DeskKey {
        var key = DeskKey(label: c.uppercased())
        key.output = c
        key.shifted = c.uppercased()
        return key
    }

    static func sign(_ lower: String, _ upper: String, _ weight: CGFloat = 1) -> DeskKey {
        var key = DeskKey(label: lower)
        key.output = lower
        key.shifted = upper
        key.weight = weight
        return key
    }

    static func act(_ label: String, _ action: String, _ weight: CGFloat = 1, repeats: Bool = false) -> DeskKey {
        var key = DeskKey(label: label)
        key.action = action
        key.weight = weight
        key.grey = true
        key.repeats = repeats
        return key
    }

    /// An action with another one on Shift (Tab and back, an arrow and a page).
    static func two(_ label: String, _ action: String, _ shiftLabel: String, _ shiftAction: String, _ weight: CGFloat = 1) -> DeskKey {
        var key = DeskKey.act(label, action, weight, repeats: true)
        key.shiftLabel = shiftLabel
        key.shiftAction = shiftAction
        return key
    }

    /// Twelve function keys stand over fifteen letters; they are grey and pearl in fours.
    static func function(_ n: Int) -> DeskKey {
        var key = DeskKey(label: "F\(n)")
        key.pf = n
        key.weight = 1.25
        key.grey = ((n - 1) / 4) % 2 == 0
        return key
    }

    static func own(_ label: String, _ special: DeskSpecial, _ weight: CGFloat = 1, grey: Bool = true) -> DeskKey {
        var key = DeskKey(label: label)
        key.special = special
        key.weight = weight
        key.grey = grey
        return key
    }

    static func gap(_ weight: CGFloat = 1) -> DeskKey {
        var key = DeskKey(label: "")
        key.weight = weight
        key.spacer = true
        return key
    }
}

/// Which blocks of the keyboard fit, and how large a key is.
private struct DeskPlan {
    var left = false
    var cursor = false
    var pad = false
    /// The width of a key of weight 1, the gap to the next key included.
    var unit: CGFloat = 0
    var row: CGFloat = 0

    /// The whole keyboard of 122 keys where a key keeps a width a finger can find; then without
    /// the number pad; then the letters with the cursor keys; then the letters alone.
    static func fit(width: CGFloat, height: CGFloat) -> DeskPlan {
        let gap = RetroKeyboard.gap
        var plan = DeskPlan()
        var units: CGFloat = 15
        let choices: [(Bool, Bool, Bool, CGFloat)] = [
            (true, true, true, 23), (true, true, false, 24), (false, true, false, 24),
        ]
        for choice in choices {
            var count: CGFloat = 15
            if choice.0 { count += 2.5 }
            if choice.1 { count += 3.5 }
            if choice.2 { count += 4.5 }
            if (width + gap) / count >= choice.3 {
                plan.left = choice.0
                plan.cursor = choice.1
                plan.pad = choice.2
                units = count
                break
            }
        }
        plan.unit = max(8, min((width + gap) / units, 54))
        let room = (height - 6 * gap - RetroKeyboard.rise) / 7
        plan.row = max(16, min(room, plan.unit * 1.7))
        return plan
    }
}

/// With the key held down the action comes again and again (iOS 17 and later).
private struct DeskRepeat: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.buttonRepeatBehavior(on ? .enabled : .disabled)
        } else {
            content
        }
    }
}

/// A key cap: a light upper edge, a dark lower one, darker while it is down.
private struct DeskCap: ButtonStyle {
    let tone: Color

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tone)
            .overlay(LinearGradient(colors: [Color.white.opacity(0.30), Color.clear], startPoint: .top, endPoint: .center)
                .allowsHitTesting(false))
            .overlay(Color.black.opacity(configuration.isPressed ? 0.25 : 0).allowsHitTesting(false))
            .overlay(alignment: .bottom) {
                Color.black.opacity(0.20).frame(height: 2).allowsHitTesting(false)
            }
            .clipShape(shape)
            .contentShape(Rectangle())
    }
}

/// The keyboard of a 5250 display station as the lower half of the desk: F13 to F24 above F1
/// to F12 over the letters, the block of ten on the left, the cursor keys and the number pad
/// on the right. English (US). It types straight into the session; the keyboard of iOS stays
/// away while it is shown.
struct RetroKeyboard: View {
    @ObservedObject var model: TerminalModel
    var onFind: () -> Void = {}
    var onScan: () -> Void = {}

    private enum Shift { case off, once, locked }
    @State private var shift = Shift.off

    fileprivate static let gap: CGFloat = 3
    /// The space between the function keys and the letters.
    fileprivate static let rise: CGFloat = 14
    private static let edge: CGFloat = 8
    private static let plate: CGFloat = 5
    private static let lip: CGFloat = 20

    private static let functionRows: [[DeskKey]] = [
        (13...24).map { DeskKey.function($0) },
        (1...12).map { DeskKey.function($0) },
    ]

    private static let leftRows: [[DeskKey]] = [
        [DeskKey.act("Attn", "attn"), DeskKey.act("SysRq", "sysreq")],
        [DeskKey.act("Clear", "clear"), DeskKey.act("ErInp", "eraseInput")],
        [DeskKey.act("Print", "print"), DeskKey.act("Help", "help")],
        [DeskKey.act("ErEOF", "eraseEof"), DeskKey.act("FMark", "fieldMark")],
        [DeskKey.own("Find", .find), DeskKey.own("Scan", .scan)],
    ]

    private static let cursorRows: [[DeskKey]] = [
        [DeskKey.act("BkTab", "backtab", repeats: true), DeskKey.act("Dup", "dup"), DeskKey.act("PgUp", "pageUp")],
        [DeskKey.act("Ins", "insert"), DeskKey.act("Del", "delete", repeats: true), DeskKey.act("PgDn", "pageDown")],
        [DeskKey.gap(), DeskKey.act("\u{2191}", "up", repeats: true), DeskKey.gap()],
        [DeskKey.act("\u{2190}", "left", repeats: true), DeskKey.act("Home", "home"), DeskKey.act("\u{2192}", "right", repeats: true)],
        [DeskKey.gap(), DeskKey.act("\u{2193}", "down", repeats: true), DeskKey.gap()],
    ]

    private static let padRows: [[DeskKey]] = [
        [DeskKey.sign(",", ","), DeskKey.sign("/", "/"), DeskKey.sign("*", "*"), DeskKey.sign("-", "-")],
        [DeskKey.sign("7", "7"), DeskKey.sign("8", "8"), DeskKey.sign("9", "9"), DeskKey.act("Fld-", "fieldMinus")],
        [DeskKey.sign("4", "4"), DeskKey.sign("5", "5"), DeskKey.sign("6", "6"), DeskKey.act("Fld+", "fieldPlus")],
        [DeskKey.sign("1", "1"), DeskKey.sign("2", "2"), DeskKey.sign("3", "3"), DeskKey.act("Exit", "fieldExit")],
        [DeskKey.sign("0", "0", 2), DeskKey.sign(".", "."), DeskKey.act("Enter", "enter")],
    ]

    /// The height the keyboard asks for at a width, with keys of their best height.
    static func naturalHeight(width: CGFloat) -> CGFloat {
        let inner = 2 * (edge + plate)
        let plan = DeskPlan.fit(width: width - inner, height: 4000)
        return 7 * plan.row + 6 * gap + rise + inner + lip
    }

    private static func letters(_ text: String) -> [DeskKey] {
        return text.map { DeskKey.letter(String($0)) }
    }

    /// The five rows of letters, fifteen keys wide. `arrows`: the cursor keys stand in the
    /// last row, because their own block has no room.
    private static func mainRows(arrows: Bool) -> [[DeskKey]] {
        let digits: [(String, String)] = [
            ("`", "~"), ("1", "!"), ("2", "@"), ("3", "#"), ("4", "$"), ("5", "%"), ("6", "^"),
            ("7", "&"), ("8", "*"), ("9", "("), ("0", ")"), ("-", "_"), ("=", "+"),
        ]
        var first = digits.map { DeskKey.sign($0.0, $0.1) }
        first.append(DeskKey.act("\u{232B}", "backspace", 2, repeats: true))
        var second = [DeskKey.two("Tab", "tab", "BkTab", "backtab", 1.5)]
        second += letters("qwertyuiop")
        second += [DeskKey.sign("[", "{"), DeskKey.sign("]", "}"), DeskKey.sign("\\", "|", 1.5)]
        var third = [DeskKey.own("Lock", .lock, 1.75)]
        third += letters("asdfghjkl")
        third += [DeskKey.sign(";", ":"), DeskKey.sign("'", "\""), DeskKey.act("FldExit", "fieldExit", 2.25)]
        var fourth = [DeskKey.own("Shift", .shift, 2.25)]
        fourth += letters("zxcvbnm")
        fourth += [DeskKey.sign(",", "<"), DeskKey.sign(".", ">"), DeskKey.sign("/", "?"), DeskKey.own("Shift", .shift, 2.75)]
        var fifth = [DeskKey.act("Reset", "reset", 2)]
        if arrows {
            fifth += [
                DeskKey.act("\u{2190}", "left", repeats: true),
                DeskKey.two("\u{2191}", "up", "PgUp", "pageUp"),
                DeskKey.two("\u{2193}", "down", "PgDn", "pageDown"),
                DeskKey.act("\u{2192}", "right", repeats: true),
                DeskKey.own("", .space, 5, grey: false),
            ]
        } else {
            fifth += [DeskKey.gap(0.5), DeskKey.own("", .space, 8, grey: false), DeskKey.gap(0.5)]
        }
        fifth.append(DeskKey.act("Enter", "enter", 4))
        return [first, second, third, fourth, fifth]
    }

    var body: some View {
        GeometryReader { geo in
            let inner = 2 * (RetroKeyboard.edge + RetroKeyboard.plate)
            let plan = DeskPlan.fit(width: geo.size.width - inner, height: geo.size.height - inner - RetroKeyboard.lip)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    DeskPlate()
                    Spacer(minLength: 0)
                }
                .frame(minHeight: RetroKeyboard.lip, maxHeight: .infinity)
                keys(plan)
            }
            .padding(RetroKeyboard.edge)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(LinearGradient(colors: [RetroColors.caseLight, RetroColors.caseDark], startPoint: .top, endPoint: .bottom))
        }
    }

    private func keys(_ plan: DeskPlan) -> some View {
        // Every block of keys stands on a dark plate of its own; the case shows between them.
        HStack(alignment: .bottom, spacing: max(0, plan.unit * 0.5 + RetroKeyboard.gap - 2 * RetroKeyboard.plate)) {
            if plan.left {
                block(RetroKeyboard.leftRows, plan)
            }
            VStack(spacing: max(0, RetroKeyboard.rise - 2 * RetroKeyboard.plate)) {
                block(RetroKeyboard.functionRows, plan)
                block(RetroKeyboard.mainRows(arrows: !plan.cursor), plan)
            }
            if plan.cursor {
                block(RetroKeyboard.cursorRows, plan)
            }
            if plan.pad {
                block(RetroKeyboard.padRows, plan)
            }
        }
    }

    private func block(_ rows: [[DeskKey]], _ plan: DeskPlan) -> some View {
        VStack(spacing: RetroKeyboard.gap) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: RetroKeyboard.gap) {
                    ForEach(0..<rows[r].count, id: \.self) { k in
                        cap(rows[r][k], plan)
                    }
                }
            }
        }
        .padding(RetroKeyboard.plate)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(RetroColors.well))
    }

    @ViewBuilder
    private func cap(_ key: DeskKey, _ plan: DeskPlan) -> some View {
        let width = max(4, key.weight * plan.unit - RetroKeyboard.gap)
        if key.spacer {
            Color.clear.frame(width: width, height: plan.row)
        } else {
            Button {
                tap(key)
            } label: {
                legend(key, size: min(plan.unit, plan.row))
            }
            .buttonStyle(DeskCap(tone: tone(key)))
            .modifier(DeskRepeat(on: key.repeats))
            .frame(width: width, height: plan.row)
            .accessibilityLabel(name(key))
            .accessibilityIdentifier("desk-" + (key.special == .space ? "space" : key.label))
        }
    }

    @ViewBuilder
    private func legend(_ key: DeskKey, size: CGFloat) -> some View {
        let up = shift != .off
        if let lower = key.output, let upper = key.shifted, upper != lower, upper != lower.uppercased() {
            // Two characters on the cap, the one that is typed now in full black.
            VStack(spacing: 0) {
                Text(verbatim: upper).opacity(up ? 1 : 0.5)
                Text(verbatim: lower).opacity(up ? 0.5 : 1)
            }
            .font(.system(size: size * 0.33, weight: .medium, design: .monospaced))
            .foregroundColor(RetroColors.legend)
        } else {
            let word = up ? (key.shiftLabel ?? key.label) : key.label
            Text(verbatim: word)
                .font(.system(size: size * (word.count > 1 ? 0.30 : 0.42), weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundColor(RetroColors.legend)
                .padding(.horizontal, 1)
        }
    }

    private func tone(_ key: DeskKey) -> Color {
        if key.special == .shift && shift != .off { return RetroColors.keyHeld }
        if key.special == .lock && shift == .locked { return RetroColors.keyHeld }
        return key.grey ? RetroColors.keyGrey : RetroColors.keyPearl
    }

    private func name(_ key: DeskKey) -> String {
        switch key.label {
        case "\u{2190}": return "Left"
        case "\u{2191}": return "Up"
        case "\u{2192}": return "Right"
        case "\u{2193}": return "Down"
        case "\u{232B}": return "Delete"
        case "": return "Space"
        default: return key.label
        }
    }

    private func tap(_ key: DeskKey) {
        Haptics.key()
        let up = shift != .off
        if let output = key.output {
            model.type(up ? (key.shifted ?? output) : output)
            if shift == .once { shift = .off }
            return
        }
        if let number = key.pf {
            model.pressPF(number)
            return
        }
        if let action = key.action {
            if up, let other = key.shiftAction {
                model.press(other)
                if shift == .once { shift = .off }
            } else {
                model.press(action)
            }
            return
        }
        guard let special = key.special else { return }
        switch special {
        case .space:
            model.type(" ")
        case .shift:
            // off -> the next key -> off; Lock holds it.
            shift = shift == .off ? .once : .off
        case .lock:
            shift = shift == .locked ? .off : .locked
        case .find:
            onFind()
        case .scan:
            onScan()
        }
    }
}
