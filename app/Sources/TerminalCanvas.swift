import SwiftUI
import UIKit

/// The 5250 screen: draws the cells, takes the on-screen and hardware keyboard, and turns a
/// tap into a cursor position.
final class TerminalCanvas: UIView, UIKeyInput {
    var state = ScreenState() {
        didSet {
            if state.cursorRow != oldValue.cursorRow || state.cursorCol != oldValue.cursorCol
                || state.rows != oldValue.rows || state.cols != oldValue.cols {
                revealCursor()
            }
            if state.cells != oldValue.cells {
                selection = nil // the text under it changed
                if !findQuery.isEmpty { updateFind() } // a new screen is searched again
            }
            setNeedsDisplay()
        }
    }
    var style = StyleSettings() {
        didSet {
            if style == oldValue { return }
            palette = Palette.of(style)
            backgroundColor = palette.background
            setNeedsDisplay()
        }
    }
    private var palette = Palette.of(.classic)
    var onText: ((String) -> Void)?
    var onAction: ((String) -> Void)?
    var onPF: ((Int) -> Void)?
    var onTap: ((Int, Int) -> Void)?
    /// Clipboard text to type at the cursor (the Paste item of the menu).
    var onPaste: ((String) -> Void)?
    /// False while another session beside this one has the keyboard: the first tap then
    /// only brings this session to the front.
    var front = true
    var onFront: (() -> Void)?
    /// The selected cells as buffer offsets, first to last. A long press selects a word,
    /// moving the finger extends it; the menu that follows copies it.
    private var selection: ClosedRange<Int>?
    private var heldWord: ClosedRange<Int>?
    private var editMenu: UIEditMenuInteraction?

    /// The app's own keyboard; nil = the keyboard of iOS.
    var ownKeyboard: TerminalKeyboard? {
        didSet {
            if ownKeyboard !== oldValue {
                reloadInputViews()
                // The keyboard that was replaced gives up its keys once it has left the screen.
                if let old = oldValue {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { old.retire() }
                }
            }
        }
    }
    override var inputView: UIView? { return softKeyboardHidden ? emptyInput : ownKeyboard }

    /// What stands in place of a keyboard while it is hidden: nothing, no height.
    private let emptyInput = UIView(frame: .zero)
    /// The keys of the shortcut bar above the keyboard, kept while the keyboard is hidden.
    private var shortcutGroups: ([UIBarButtonItemGroup], [UIBarButtonItemGroup])?

    /// The keyboard on the screen is hidden (the Keyboard key of the key bar, or a keyboard is
    /// attached). The view stays first responder: a keyboard that is attached sends its keys
    /// to the first responder, so a view that gave that up would hear nothing, whatever is
    /// or is not drawn on the screen.
    var softKeyboardHidden = false {
        didSet {
            if softKeyboardHidden == oldValue { return }
            let item = inputAssistantItem
            if softKeyboardHidden {
                shortcutGroups = (item.leadingBarButtonGroups, item.trailingBarButtonGroups)
                item.leadingBarButtonGroups = []
                item.trailingBarButtonGroups = []
            } else if let groups = shortcutGroups {
                item.leadingBarButtonGroups = groups.0
                item.trailingBarButtonGroups = groups.1
                shortcutGroups = nil
            }
            exchangeInputView()
        }
    }

    /// iOS asks for the input view again. In place of one of the app's keyboards it does
    /// not take the empty view on reloadInputViews(): the keyboard stayed on the screen
    /// (seen on iOS 27; in place of its own keyboard it takes it). The view then lets go of
    /// the keys and takes them again at once, so iOS starts afresh; the way back is made
    /// the same way.
    private func exchangeInputView() {
        if ownKeyboard != nil && isFirstResponder {
            UIView.performWithoutAnimation {
                _ = resignFirstResponder()
                _ = becomeFirstResponder()
            }
        } else {
            reloadInputViews()
        }
    }

    /// The session can take keys (a connection, no sheet in front, nothing else with the
    /// keyboard). Without it this view does not become first responder, whoever asks: a tap,
    /// or iOS bringing the keyboard back after the device was turned.
    var wantsKeyboard = true

    /// The room the app's keyboard has here: the size classes of this view decide, not the
    /// kind of device. A keyboard on its side is told the space under it the system keeps.
    private var keyboardShape: TerminalKeyboard.Shape {
        return TerminalKeyboard.Shape.of(traitCollection)
    }

    private var keyboardInset: CGFloat {
        return keyboardShape == .side ? (window?.safeAreaInsets.bottom ?? 0) : 0
    }

    /// One of the app's keyboards for this view, as its room is now.
    func makeKeyboard(_ kind: KeyboardLayout) -> TerminalKeyboard {
        let board = TerminalKeyboard(kind: kind, shape: keyboardShape, inset: keyboardInset)
        board.target = self
        board.onAction = { [weak self] action in self?.onAction?(action) }
        board.onPF = { [weak self] number in self?.onPF?(number) }
        board.onReplace = { [weak self] next in self?.ownKeyboard = next }
        return board
    }

    /// Zoom and position changed by the fingers (kept by the session, so a tab keeps its view).
    var onViewChange: ((CGFloat, CGPoint) -> Void)?

    /// 1 = the whole screen fits the view. Pinch enlarges it, a drag moves it.
    private var zoom: CGFloat = 1
    /// How far the enlarged screen is shifted to the left and up, in points.
    private var pan = CGPoint.zero
    private var pinchStartZoom: CGFloat = 1
    private var dragRecognizer: UIPanGestureRecognizer?
    private static let maxZoom: CGFloat = 6
    /// Fill the width: the characters are widened at most this much.
    private static let maxStretch: CGFloat = 2
    /// The screen is not shrunk below this font size only to make its height fit: with a
    /// keyboard up in landscape it scrolls and follows the cursor.
    private static let readableSize: CGFloat = 9
    /// Follows the top of the keyboard and its key bar (the keyboard layout guide), so the
    /// view knows how much of itself they cover.
    private let keyboardEdge = UIView()
    /// The size the view had when it was last laid out.
    private var laidOut = CGSize.zero

    /// The height of the view that the keyboard and its key bar leave free. The layout
    /// around the view normally ends above them already; where it does not (an iPhone on
    /// its side), the screen is fitted and scrolled within what can be seen.
    private var visibleHeight: CGFloat {
        let edge = keyboardEdge.frame.maxY
        if edge > 40 && edge < bounds.height { return edge }
        return bounds.height
    }

    // UITextInputTraits: a terminal wants the keys as typed.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
    /// The app is dark: so is what iOS draws behind a keyboard.
    var keyboardAppearance: UIKeyboardAppearance = .dark

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        contentMode = .redraw
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:))))
        let drag = UIPanGestureRecognizer(target: self, action: #selector(handleDrag(_:)))
        drag.maximumNumberOfTouches = 2
        addGestureRecognizer(drag)
        dragRecognizer = drag
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.4
        addGestureRecognizer(hold)
        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu
        if TerminalCanvas.testHooks {
            isAccessibilityElement = true
            accessibilityIdentifier = "terminal"
            // Where the keyboard on the screen starts, as the system announces it.
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidChangeFrameNotification, object: nil, queue: .main) { note in
                if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                    TerminalCanvas.keyboardTop = frame.minY
                }
            }
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
                TerminalCanvas.keyboardTop = 0
            }
        }
        keyboardEdge.isHidden = true
        keyboardEdge.isUserInteractionEnabled = false
        keyboardEdge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyboardEdge)
        NSLayoutConstraint.activate([
            keyboardEdge.leadingAnchor.constraint(equalTo: leadingAnchor),
            keyboardEdge.widthAnchor.constraint(equalToConstant: 1),
            keyboardEdge.heightAnchor.constraint(equalToConstant: 1),
            keyboardEdge.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: layout

    private struct Grid {
        var font: UIFont
        var cellW: CGFloat
        var cellH: CGFloat
        var originX: CGFloat
        var originY: CGFloat
        /// How much wider than the font a cell is (fill the width); 1 = as the font.
        var stretch: CGFloat
    }

    private struct Metrics {
        var font: UIFont
        var cellW: CGFloat
        var cellH: CGFloat
        var width: CGFloat  // of the whole screen
        var height: CGFloat
        var stretch: CGFloat
    }

    /// The font and cell size at a zoom factor: at 1 the whole screen fits the view.
    private func metrics(zoom factor: CGFloat) -> Metrics {
        let weight: UIFont.Weight = style.boldText ? .semibold : .regular
        let probe = UIFont.monospacedSystemFont(ofSize: 10, weight: weight)
        let w10 = ("M" as NSString).size(withAttributes: [.font: probe]).width
        let h10 = probe.lineHeight
        let cols = CGFloat(max(state.cols, 1))
        let rows = CGFloat(max(state.rows, 1))
        let widthFit = bounds.width / cols / w10 * 10
        let heightFit = visibleHeight / rows / h10 * 10
        // The whole screen fits the view, but a short view (a keyboard up in landscape) does
        // not shrink it below a readable size: the screen then scrolls and follows the cursor.
        let fit = max(4, min(widthFit, max(heightFit, min(widthFit, TerminalCanvas.readableSize))))
        // Fill the width: a screen that would stand in the middle is widened to the edges.
        var stretch: CGFloat = 1
        if style.fillWidth {
            let natural = w10 * fit / 10 * cols
            if natural > 0 && natural < bounds.width {
                stretch = min(TerminalCanvas.maxStretch, bounds.width / natural)
            }
        }
        let size = fit * factor
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        let cellW = w10 * size / 10 * stretch
        let cellH = h10 * size / 10
        return Metrics(font: font, cellW: cellW, cellH: cellH, width: cellW * cols, height: cellH * rows, stretch: stretch)
    }

    /// Test runs in CI (TN5250_UITEST_HOOKS): the view tells the layout test where it stands,
    /// how much of it the keyboard leaves free and how many rows of the screen are in sight.
    static let testHooks = ProcessInfo.processInfo.environment["TN5250_UITEST_HOOKS"] != nil
    private static var keyboardTop: CGFloat = 0

    override var accessibilityValue: String? {
        get { return TerminalCanvas.testHooks ? layoutFacts() : super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }

    private func layoutFacts() -> String {
        let m = metrics(zoom: zoom)
        let shown = min(visibleHeight, m.height)
        let rows = m.cellH > 0 ? Int((shown / m.cellH + 0.02).rounded(.down)) : 0
        let safe = window?.safeAreaInsets ?? .zero
        let frame = convert(bounds, to: nil)
        // The top of the keyboard as the system's guide has it, and the keys of the app's own.
        let guide = TerminalCanvas.keyboardTop
        let keys = ownKeyboard?.keysFrame ?? .zero
        return String(format: "rows=%d;of=%d;cellH=%.1f;cellW=%.1f;stretch=%.2f;visible=%.1f;top=%.1f;height=%.1f;safe=%.1f,%.1f,%.1f,%.1f;guide=%.1f;keys=%.1f,%.1f,%.1f,%.1f;boards=%d",
                      rows, state.rows, Double(m.cellH), Double(m.cellW), Double(m.stretch), Double(visibleHeight),
                      Double(frame.minY), Double(frame.height),
                      Double(safe.left), Double(safe.top), Double(safe.right), Double(safe.bottom), Double(guide),
                      Double(keys.minX), Double(keys.minY), Double(keys.width), Double(keys.height), TerminalKeyboard.alive)
    }

    /// The screen is larger than the view: enlarged by the fingers, or too tall for a short view.
    private func overflows() -> Bool {
        if bounds.width <= 0 || bounds.height <= 0 { return false }
        let m = metrics(zoom: zoom)
        return m.width > bounds.width + 0.5 || m.height > visibleHeight + 0.5
    }

    private func grid() -> Grid {
        let m = metrics(zoom: zoom)
        // A screen narrower than the view sits in the middle; a wider one starts at -pan.
        let originX = m.width <= bounds.width ? (bounds.width - m.width) / 2 : -min(max(pan.x, 0), m.width - bounds.width)
        let originY = m.height <= visibleHeight ? 0 : -min(max(pan.y, 0), m.height - visibleHeight)
        return Grid(font: m.font, cellW: m.cellW, cellH: m.cellH, originX: originX, originY: originY, stretch: m.stretch)
    }

    // MARK: zoom

    /// Puts back the zoom and position a session had (a tab switch makes a new view).
    func restoreView(zoom factor: CGFloat, pan offset: CGPoint) {
        zoom = min(max(factor, 1), TerminalCanvas.maxZoom)
        pan = offset
        setNeedsDisplay()
    }

    private func clampPan() {
        let m = metrics(zoom: zoom)
        pan = CGPoint(x: min(max(pan.x, 0), max(0, m.width - bounds.width)),
                      y: min(max(pan.y, 0), max(0, m.height - visibleHeight)))
    }

    private func viewChanged() {
        clampPan()
        setNeedsDisplay()
        onViewChange?(zoom, pan)
    }

    /// Moves a screen that is larger than the view so the cursor is in view (typing must stay
    /// visible). `notify` is false from a layout pass, where only the drawing follows.
    private func revealCursor(notify: Bool = true) {
        if !overflows() { return }
        let m = metrics(zoom: zoom)
        let x = CGFloat(state.cursorCol) * m.cellW
        let y = CGFloat(state.cursorRow) * m.cellH
        var next = pan
        if x < next.x { next.x = x - m.cellW }
        if x + m.cellW > next.x + bounds.width { next.x = x + 2 * m.cellW - bounds.width }
        if y < next.y { next.y = y }
        if y + m.cellH > next.y + visibleHeight { next.y = y + m.cellH - visibleHeight }
        pan = next
        clampPan()
        if notify { onViewChange?(zoom, pan) }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pinchStartZoom = zoom
        case .changed:
            // The spot between the fingers stays where it is while the size changes.
            let point = recognizer.location(in: self)
            let before = grid()
            let col = (point.x - before.originX) / before.cellW
            let row = (point.y - before.originY) / before.cellH
            zoom = min(max(pinchStartZoom * recognizer.scale, 1), TerminalCanvas.maxZoom)
            let after = metrics(zoom: zoom)
            pan = CGPoint(x: col * after.cellW - point.x, y: row * after.cellH - point.y)
            viewChanged()
        default:
            break
        }
    }

    @objc private func handleDrag(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state != .changed { return }
        let move = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        pan = CGPoint(x: pan.x - move.x, y: pan.y - move.y)
        viewChanged()
    }

    /// A drag only moves an enlarged screen; at normal size a touch is a tap on a position.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === dragRecognizer { return zoom > 1.01 || overflows() }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        TestPulse.hit("canvasLayout")
        // A keyboard that came up made the view shorter: the cursor's row stays in sight.
        revealCursor(notify: false)
        clampPan()
        setNeedsDisplay()
        // The room changed (the device was turned, the window resized): the app's keyboard for it.
        fitKeyboard()
        // On iOS 27 the keyboard of an upright iPhone stayed after the turn: the view had its
        // new size before its size classes said so. Looked at once more when things settled.
        if bounds.size != laidOut {
            laidOut = bounds.size
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.fitKeyboard() }
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        fitKeyboard()
    }

    /// The app's keyboard is exchanged for one made for the room the view has now, when the
    /// one it has was made for another.
    func fitKeyboard() {
        if keyboardFits == false {
            DispatchQueue.main.async { [weak self] in self?.matchKeyboard() }
        }
    }

    /// The app's keyboard was made for the room this view has now (nil: the keyboard of iOS).
    private var keyboardFits: Bool? {
        guard let board = ownKeyboard, window != nil else { return nil }
        return board.shape == keyboardShape && abs(board.inset - keyboardInset) < 0.5
    }

    private func matchKeyboard() {
        guard let board = ownKeyboard, keyboardFits == false else { return }
        ownKeyboard = board.copy(shape: keyboardShape, inset: keyboardInset)
    }

    // MARK: drawing

    override func draw(_ rect: CGRect) {
        TestPulse.hit("canvasDraw")
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(palette.background.cgColor)
        ctx.fill(bounds)
        let background = palette.background
        let colors = palette

        let g = grid()
        let rows = state.rows
        let cols = state.cols
        let count = min(rows * cols, state.cells.count / ScreenState.cellBytes)

        // Hotspots: a soft plate behind every label that acts on a tap.
        let spots = state.hotspots.count / ScreenState.hotspotBytes
        if spots > 0 {
            palette.cursor.withAlphaComponent(0.16).setFill()
            state.hotspots.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for i in 0..<spots {
                    let o = i * ScreenState.hotspotBytes
                    let row = Int(raw[o])
                    let col = Int(raw[o + 1])
                    let length = Int(raw[o + 2])
                    if row >= rows || col + length > cols || length == 0 { continue }
                    let plate = CGRect(x: g.originX + CGFloat(col) * g.cellW - g.cellW * 0.3,
                                       y: g.originY + CGFloat(row) * g.cellH + 0.5,
                                       width: CGFloat(length) * g.cellW + g.cellW * 0.6,
                                       height: g.cellH - 1)
                    UIBezierPath(roundedRect: plate, cornerRadius: g.cellH * 0.22).fill()
                }
            }
        }

        // The enhanced interface: window frames, buttons and scroll bars, under the text.
        GuiPainter.draw(state.gui, in: ctx,
                        layout: GuiPainter.Layout(originX: g.originX, originY: g.originY, cellW: g.cellW, cellH: g.cellH, font: g.font),
                        palette: palette)

        if count > 0 {
            state.cells.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for i in 0..<count {
                    let o = i * ScreenState.cellBytes
                    let flags = raw[o + 5]
                    if flags & 0x01 != 0 { continue } // the attribute byte: a plain blank
                    if raw[o + 7] & 0x01 != 0 { continue } // a control is drawn in place of this cell
                    let reverse = flags & 0x08 != 0
                    let underline = flags & 0x10 != 0
                    let nondisplay = flags & 0x80 != 0
                    let isNull = flags & 0x02 != 0
                    let inField = flags & 0x04 != 0
                    if isNull && !inField { continue }
                    let code = UInt32(raw[o]) | UInt32(raw[o + 1]) << 8 | UInt32(raw[o + 2]) << 16 | UInt32(raw[o + 3]) << 24
                    let colorIndex = Int(raw[o + 4])
                    let color = colors.color(colorIndex)
                    let x = g.originX + CGFloat(i % cols) * g.cellW
                    let y = g.originY + CGFloat(i / cols) * g.cellH
                    // An enlarged screen has cells outside the view: skip them.
                    if x > bounds.maxX || y > bounds.maxY || x + g.cellW < 0 || y + g.cellH < 0 { continue }
                    let cell = CGRect(x: x, y: y, width: g.cellW, height: g.cellH)
                    if reverse && !nondisplay {
                        ctx.setFillColor(color.cgColor)
                        ctx.fill(cell)
                    }
                    if underline { // also under a hidden field, so a password field shows where to type
                        ctx.setFillColor(color.cgColor)
                        ctx.fill(CGRect(x: x, y: y + g.cellH - 1.5, width: g.cellW, height: 1))
                    }
                    if nondisplay || code == 0x20 || code == 0 { continue }
                    guard let scalar = Unicode.Scalar(code) else { continue }
                    let text = String(Character(scalar)) as NSString
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: g.font,
                        .foregroundColor: reverse ? background : color,
                    ]
                    if g.stretch > 1.001 {
                        // Fill the width: the character is drawn as wide as its cell.
                        ctx.saveGState()
                        ctx.translateBy(x: x, y: y)
                        ctx.scaleBy(x: g.stretch, y: 1)
                        text.draw(at: .zero, withAttributes: attributes)
                        ctx.restoreGState()
                    } else {
                        text.draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
                    }
                }
            }
        }

        if let range = selection, cols > 0 {
            UIColor(red: 0.20, green: 0.55, blue: 1.0, alpha: 0.40).setFill()
            var row = range.lowerBound / cols
            let lastRow = range.upperBound / cols
            while row <= lastRow {
                let from = max(range.lowerBound, row * cols) - row * cols
                let to = min(range.upperBound, row * cols + cols - 1) - row * cols
                ctx.fill(CGRect(x: g.originX + CGFloat(from) * g.cellW, y: g.originY + CGFloat(row) * g.cellH,
                                width: CGFloat(to - from + 1) * g.cellW, height: g.cellH))
                row += 1
            }
        }

        // Find on screen: every match marked, the current one stronger.
        if !findMatches.isEmpty && cols > 0 {
            let current = ((findCurrent % findMatches.count) + findMatches.count) % findMatches.count
            for (number, match) in findMatches.enumerated() {
                if number == current {
                    UIColor(red: 1.0, green: 0.55, blue: 0.0, alpha: 0.70).setFill()
                } else {
                    UIColor(red: 1.0, green: 0.90, blue: 0.0, alpha: 0.38).setFill()
                }
                let row = match.lowerBound / cols
                let col = match.lowerBound % cols
                ctx.fill(CGRect(x: g.originX + CGFloat(col) * g.cellW, y: g.originY + CGFloat(row) * g.cellH,
                                width: CGFloat(match.count) * g.cellW, height: g.cellH))
            }
        }

        // The cursor. The block is translucent, so the character under it stays readable.
        let cx = g.originX + CGFloat(state.cursorCol) * g.cellW
        let cy = g.originY + CGFloat(state.cursorRow) * g.cellH
        switch style.cursor {
        case .block:
            ctx.setFillColor(palette.cursor.cgColor)
            ctx.fill(CGRect(x: cx, y: cy, width: g.cellW, height: g.cellH))
        case .underline:
            ctx.setFillColor(palette.cursor.withAlphaComponent(0.95).cgColor)
            ctx.fill(CGRect(x: cx, y: cy + g.cellH - max(2, g.cellH * 0.14), width: g.cellW, height: max(2, g.cellH * 0.14)))
        case .bar:
            ctx.setFillColor(palette.cursor.withAlphaComponent(0.95).cgColor)
            ctx.fill(CGRect(x: cx, y: cy, width: max(2, g.cellW * 0.18), height: g.cellH))
        }
    }

    // MARK: touch

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if !front {
            onFront?()
            return
        }
        if wantsKeyboard && !isFirstResponder { becomeFirstResponder() }
        if selection != nil {
            // A tap with a selection on screen only takes the selection away.
            selection = nil
            setNeedsDisplay()
            return
        }
        guard let point = touches.first?.location(in: self) else { return }
        let g = grid()
        let col = Int((point.x - g.originX) / g.cellW)
        let row = Int((point.y - g.originY) / g.cellH)
        if row >= 0 && row < state.rows && col >= 0 && col < state.cols {
            onTap?(row, col)
        }
    }

    // MARK: find on screen

    /// The text to find on the screen, upper and lower case alike; empty = no search.
    var findQuery = "" {
        didSet {
            if findQuery != oldValue { updateFind() }
        }
    }
    /// Which match is the current one: any integer, taken modulo the number of matches.
    var findCurrent = 0 {
        didSet {
            if findCurrent != oldValue {
                revealMatch()
                setNeedsDisplay()
            }
        }
    }
    /// The number of matches, reported when it changes.
    var onFindCount: ((Int) -> Void)?
    private var findMatches: [ClosedRange<Int>] = []

    private func lowered(_ character: Character) -> Character {
        return String(character).lowercased().first ?? character
    }

    private func updateFind() {
        var matches: [ClosedRange<Int>] = []
        let needle = findQuery.lowercased().map { $0 }
        let cols = state.cols
        if !needle.isEmpty && cols > 0 && needle.count <= cols {
            for row in 0..<state.rows {
                var line: [Character] = []
                line.reserveCapacity(cols)
                for col in 0..<cols {
                    line.append(lowered(character(at: row * cols + col)))
                }
                var col = 0
                while col + needle.count <= cols {
                    var same = true
                    for offset in 0..<needle.count where line[col + offset] != needle[offset] {
                        same = false
                        break
                    }
                    if same {
                        let first = row * cols + col
                        matches.append(first...(first + needle.count - 1))
                        col += needle.count
                    } else {
                        col += 1
                    }
                }
            }
        }
        let changed = matches.count != findMatches.count
        findMatches = matches
        revealMatch()
        setNeedsDisplay()
        if changed {
            let count = matches.count
            DispatchQueue.main.async { [weak self] in self?.onFindCount?(count) }
        }
    }

    /// Moves an enlarged screen so the current match is in view.
    private func revealMatch() {
        if findMatches.isEmpty || !overflows() || state.cols <= 0 { return }
        let current = ((findCurrent % findMatches.count) + findMatches.count) % findMatches.count
        let match = findMatches[current]
        let m = metrics(zoom: zoom)
        let x = CGFloat(match.lowerBound % state.cols) * m.cellW
        let y = CGFloat(match.lowerBound / state.cols) * m.cellH
        let width = CGFloat(match.count) * m.cellW
        var next = pan
        if x < next.x { next.x = x - m.cellW }
        if x + width > next.x + bounds.width { next.x = x + width + m.cellW - bounds.width }
        if y < next.y { next.y = y }
        if y + m.cellH > next.y + bounds.height { next.y = y + m.cellH - bounds.height }
        pan = next
        clampPan()
        onViewChange?(zoom, pan)
    }

    // MARK: selection and clipboard

    /// The buffer offset of the cell at a point; clamped moves a point outside onto the edge.
    private func cellIndex(at point: CGPoint, clamped: Bool) -> Int? {
        let g = grid()
        if state.cols <= 0 || state.rows <= 0 || g.cellW <= 0 || g.cellH <= 0 { return nil }
        var col = Int(((point.x - g.originX) / g.cellW).rounded(.down))
        var row = Int(((point.y - g.originY) / g.cellH).rounded(.down))
        if clamped {
            col = min(max(col, 0), state.cols - 1)
            row = min(max(row, 0), state.rows - 1)
        } else if row < 0 || row >= state.rows || col < 0 || col >= state.cols {
            return nil
        }
        return row * state.cols + col
    }

    /// The character of a cell; a blank for an empty or hidden one.
    private func character(at index: Int) -> Character {
        let cells = state.cells
        let o = index * ScreenState.cellBytes
        if index < 0 || o + 4 > cells.count { return " " }
        let at = cells.startIndex + o
        let code = UInt32(cells[at]) | UInt32(cells[at + 1]) << 8 | UInt32(cells[at + 2]) << 16 | UInt32(cells[at + 3]) << 24
        guard code != 0, let scalar = Unicode.Scalar(code) else { return " " }
        return Character(scalar)
    }

    /// The word at a cell: the run of non-blank cells around it on its row.
    private func wordRange(around index: Int) -> ClosedRange<Int> {
        let cols = max(state.cols, 1)
        let rowStart = index / cols * cols
        if character(at: index) == " " { return index...index }
        var first = index
        var last = index
        while first > rowStart && character(at: first - 1) != " " { first -= 1 }
        while last < rowStart + cols - 1 && character(at: last + 1) != " " { last += 1 }
        return first...last
    }

    /// The text of a range of cells, one line per row, without the blanks at the line ends.
    private func screenText(in range: ClosedRange<Int>) -> String {
        let cols = max(state.cols, 1)
        var lines: [String] = []
        var row = range.lowerBound / cols
        let lastRow = range.upperBound / cols
        while row <= lastRow {
            let from = max(range.lowerBound, row * cols)
            let to = min(range.upperBound, row * cols + cols - 1)
            var line = ""
            if from <= to {
                for index in from...to { line.append(character(at: index)) }
            }
            while line.hasSuffix(" ") { line.removeLast() }
            lines.append(line)
            row += 1
        }
        return lines.joined(separator: "\n")
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            if wantsKeyboard && !isFirstResponder { becomeFirstResponder() }
            if let index = cellIndex(at: point, clamped: false), character(at: index) != " " {
                let word = wordRange(around: index)
                heldWord = word
                selection = word
                UISelectionFeedbackGenerator().selectionChanged()
            } else {
                heldWord = nil
                selection = nil
            }
            setNeedsDisplay()
        case .changed:
            guard let word = heldWord, let index = cellIndex(at: point, clamped: true) else { return }
            selection = min(word.lowerBound, index)...max(word.upperBound, index)
            setNeedsDisplay()
        case .ended:
            heldWord = nil
            editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        default:
            heldWord = nil
        }
    }

    private func copySelection() {
        if let range = selection {
            UIPasteboard.general.string = screenText(in: range)
        }
        selection = nil
        setNeedsDisplay()
    }

    private func copyScreen() {
        let count = state.rows * state.cols
        if count > 0 {
            UIPasteboard.general.string = screenText(in: 0...(count - 1))
        }
        selection = nil
        setNeedsDisplay()
    }

    private func pasteClipboard() {
        selection = nil
        setNeedsDisplay()
        if let text = UIPasteboard.general.string, !text.isEmpty {
            onPaste?(text)
        }
    }

    // MARK: keyboard

    override var canBecomeFirstResponder: Bool { return wantsKeyboard }

    var hasText: Bool { true }

    func insertText(_ text: String) {
        switch text {
        case "\n", "\r": onAction?("enter")
        case "\t": onAction?("tab")
        default: onText?(text)
        }
    }

    func deleteBackward() { onAction?("backspace") }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key else { continue }
            let shift = key.modifierFlags.contains(.shift)
            if let n = TerminalCanvas.functionKey(key.keyCode) {
                onPF?(shift ? n + 12 : n)
                handled = true
                continue
            }
            var action: String?
            switch key.keyCode {
            case .keyboardUpArrow: action = "up"
            case .keyboardDownArrow: action = "down"
            case .keyboardLeftArrow: action = "left"
            case .keyboardRightArrow: action = "right"
            case .keyboardPageUp: action = "pageUp"
            case .keyboardPageDown: action = "pageDown"
            case .keyboardHome: action = "home"
            case .keyboardEnd: action = "endOfField"
            case .keyboardDeleteForward: action = "delete"
            case .keyboardInsert: action = "insert"
            case .keyboardEscape: action = "attn"
            case .keyboardTab: action = shift ? "backtab" : nil
            case .keyboardLeftControl: action = "reset"
            case .keyboardRightControl: action = "enter"
            case .keypadEnter: action = "enter"
            default: action = nil
            }
            if let action = action {
                onAction?(action)
                handled = true
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    private static func functionKey(_ code: UIKeyboardHIDUsage) -> Int? {
        switch code {
        case .keyboardF1: return 1
        case .keyboardF2: return 2
        case .keyboardF3: return 3
        case .keyboardF4: return 4
        case .keyboardF5: return 5
        case .keyboardF6: return 6
        case .keyboardF7: return 7
        case .keyboardF8: return 8
        case .keyboardF9: return 9
        case .keyboardF10: return 10
        case .keyboardF11: return 11
        case .keyboardF12: return 12
        default: return nil
        }
    }
}

extension TerminalCanvas: UIEditMenuInteractionDelegate {
    /// The menu after a long press: Copy for a selection, the whole screen, Paste.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        var items: [UIMenuElement] = []
        if selection != nil {
            items.append(UIAction(title: "Copy") { [weak self] _ in self?.copySelection() })
        }
        items.append(UIAction(title: "Copy screen") { [weak self] _ in self?.copyScreen() })
        if UIPasteboard.general.hasStrings {
            items.append(UIAction(title: "Paste") { [weak self] _ in self?.pasteClipboard() })
        }
        return UIMenu(children: items)
    }
}

/// SwiftUI wrapper of the canvas.
struct TerminalView: UIViewRepresentable {
    @ObservedObject var model: TerminalModel
    /// The keyboard is on the screen. False hides it, the view still takes the keys of a
    /// keyboard that is attached.
    var showKeyboard: Bool
    /// The view takes keys at all (see TerminalCanvas.wantsKeyboard).
    var acceptKeys = true
    /// The keyboard of iOS, or one of the app's own.
    var keyboard = KeyboardLayout.system
    /// Find on screen: the text, which match is current, and where the count goes.
    var find = ""
    var findIndex = 0
    var onFindCount: ((Int) -> Void)?
    /// This session has the keyboard (always, unless two sessions stand side by side).
    var front = true
    var onFront: (() -> Void)?

    func makeUIView(context: Context) -> TerminalCanvas {
        let view = TerminalCanvas(frame: .zero)
        view.onText = { [weak model] text in model?.type(text) }
        view.onAction = { [weak model] action in model?.press(action) }
        view.onPF = { [weak model] n in model?.pressPF(n) }
        view.onTap = { [weak model] row, col in
            guard let model = model else { return }
            if model.tapControl(row: row, col: col) { return }
            if !model.tapHotspot(row: row, col: col) {
                model.setCursor(row: row, col: col)
            }
        }
        view.onPaste = { [weak model] text in model?.paste(text) }
        view.restoreView(zoom: model.viewZoom, pan: model.viewPan)
        view.onViewChange = { [weak model] zoom, pan in
            model?.viewZoom = zoom
            model?.viewPan = pan
        }
        return view
    }

    func updateUIView(_ view: TerminalCanvas, context: Context) {
        TestPulse.hit("update")
        if keyboard == .system {
            if view.ownKeyboard != nil { view.ownKeyboard = nil }
        } else if view.ownKeyboard?.kind != keyboard {
            view.ownKeyboard = view.makeKeyboard(keyboard)
        }
        view.style = model.profile.style
        view.state = model.screen
        view.front = front
        view.onFront = onFront
        view.onFindCount = onFindCount
        view.wantsKeyboard = acceptKeys
        view.softKeyboardHidden = !showKeyboard
        if view.findQuery != find { view.findQuery = find }
        if view.findCurrent != findIndex { view.findCurrent = findIndex }
        DispatchQueue.main.async {
            view.fitKeyboard()
            if acceptKeys && !view.isFirstResponder {
                view.becomeFirstResponder()
            } else if !acceptKeys && view.isFirstResponder {
                view.resignFirstResponder()
            }
        }
    }
}
