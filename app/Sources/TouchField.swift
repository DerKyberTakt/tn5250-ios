import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The home screen answers the hand. Behind everything lies a field of dim dots; from every
/// touch a ring runs out and lights the dots it passes, pushing them a little outward as a
/// lens would. A finger that moves leaves a trail of smaller rings. Nothing moves while
/// nothing is touched: the drawing stands still until the next touch.
final class TouchField: ObservableObject {
    struct Ripple {
        var point: CGPoint
        var start: Date
        var strength: Double
        /// A ring that stands still at this part of its life (pictures in CI).
        var frozen: Double?
    }

    @Published private(set) var ripples: [Ripple] = []
    /// How long a ring lives, in seconds.
    static let life: TimeInterval = 1.25
    private var lastTrail = Date.distantPast

    init() {
        // TN5250_UITEST_RIPPLE shows a ring halfway out (pictures in CI).
        if ProcessInfo.processInfo.environment["TN5250_UITEST_RIPPLE"] != nil {
            ripples = [Ripple(point: CGPoint(x: 200, y: 420), start: Date(), strength: 1, frozen: 0.42)]
        }
    }

    func touch(at point: CGPoint, moved: Bool) {
        let now = Date()
        if moved && now.timeIntervalSince(lastTrail) < 0.09 { return }
        lastTrail = now
        var next = ripples.filter { $0.frozen != nil || now.timeIntervalSince($0.start) <= TouchField.life }
        if next.count > 14 { next.removeFirst(next.count - 14) }
        next.append(Ripple(point: point, start: now, strength: moved ? 0.4 : 1, frozen: nil))
        ripples = next
        DispatchQueue.main.asyncAfter(deadline: .now() + TouchField.life + 0.05) { [weak self] in
            self?.expire()
        }
    }

    /// Rings that have run out leave; with none left the drawing stops.
    private func expire() {
        let now = Date()
        let alive = ripples.filter { $0.frozen != nil || now.timeIntervalSince($0.start) <= TouchField.life }
        if alive.count != ripples.count { ripples = alive }
    }
}

/// The field of dots and its rings, behind the home screen. It takes no touch itself: a
/// watcher on the window tells it where the hand is.
struct TouchFieldView: View {
    @StateObject private var field = TouchField()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let step: CGFloat = 24

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: field.ripples.isEmpty)) { timeline in
            Canvas { context, size in
                draw(&context, size: size, now: timeline.date)
            }
        }
        .background(TouchSensor { point, moved in field.touch(at: point, moved: moved) })
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, now: Date) {
        let step = TouchFieldView.step
        let cols = Int(size.width / step) + 1
        let rows = Int(size.height / step) + 1
        let left = (size.width - CGFloat(cols - 1) * step) / 2
        let top = (size.height - CGFloat(rows - 1) * step) / 2

        // The field at rest.
        var still = Path()
        for row in 0..<rows {
            for col in 0..<cols {
                still.addEllipse(in: CGRect(x: left + CGFloat(col) * step - 0.8, y: top + CGFloat(row) * step - 0.8, width: 1.6, height: 1.6))
            }
        }
        context.fill(still, with: .color(Color.white.opacity(0.07)))

        for ripple in field.ripples {
            let part = ripple.frozen ?? (now.timeIntervalSince(ripple.start) / TouchField.life)
            if part < 0 || part > 1 { continue }
            let fade = (1 - part) * ripple.strength
            // A glow where the finger is.
            let glow = CGFloat(60 + 50 * part)
            context.fill(Path(ellipseIn: CGRect(x: ripple.point.x - glow, y: ripple.point.y - glow, width: glow * 2, height: glow * 2)),
                         with: .radialGradient(Gradient(colors: [AppColors.accent.opacity(0.20 * fade), AppColors.accent.opacity(0)]),
                                               center: ripple.point, startRadius: 0, endRadius: glow))
            if reduceMotion { continue }
            // The ring: fast at first, slower as it runs out.
            let eased = 1 - (1 - part) * (1 - part)
            let radius = CGFloat(30 + 540 * eased)
            let band: CGFloat = 46
            let reach = radius + band
            let firstCol = max(0, Int((ripple.point.x - reach - left) / step))
            let lastCol = min(cols - 1, Int((ripple.point.x + reach - left) / step) + 1)
            let firstRow = max(0, Int((ripple.point.y - reach - top) / step))
            let lastRow = min(rows - 1, Int((ripple.point.y + reach - top) / step) + 1)
            if firstCol > lastCol || firstRow > lastRow { continue }
            for row in firstRow...lastRow {
                for col in firstCol...lastCol {
                    let x = left + CGFloat(col) * step
                    let y = top + CGFloat(row) * step
                    let dx = x - ripple.point.x
                    let dy = y - ripple.point.y
                    let distance = max(0.001, (dx * dx + dy * dy).squareRoot())
                    let near = 1 - abs(distance - radius) / band
                    if near <= 0 { continue }
                    let lit = Double(near) * fade
                    let push = CGFloat(lit) * 6
                    let dot = 1.6 + 2.8 * CGFloat(lit)
                    let px = x + dx / distance * push
                    let py = y + dy / distance * push
                    context.fill(Path(ellipseIn: CGRect(x: px - dot / 2, y: py - dot / 2, width: dot, height: dot)),
                                 with: .color(AppColors.accent.opacity(min(1, 0.9 * lit + 0.05))))
                }
            }
        }
    }
}

/// Puts a watcher on the window the home screen is in, and takes it off again when the
/// home screen leaves.
private struct TouchSensor: UIViewRepresentable {
    let onTouch: (CGPoint, Bool) -> Void

    func makeUIView(context: Context) -> SensorView {
        let view = SensorView()
        view.isUserInteractionEnabled = false
        view.onTouch = onTouch
        return view
    }

    func updateUIView(_ view: SensorView, context: Context) {
        view.onTouch = onTouch
    }

    final class SensorView: UIView {
        var onTouch: ((CGPoint, Bool) -> Void)?
        private var watcher: TouchWatcher?
        private weak var watched: UIWindow?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let old = watcher {
                watched?.removeGestureRecognizer(old)
                watcher = nil
            }
            guard let window = window else { return }
            let next = TouchWatcher(target: nil, action: nil)
            next.onTouch = { [weak self] point, moved in self?.onTouch?(point, moved) }
            next.cancelsTouchesInView = false
            next.delaysTouchesBegan = false
            next.delaysTouchesEnded = false
            next.delegate = next
            window.addGestureRecognizer(next)
            watcher = next
            watched = window
        }
    }
}

/// Sees every touch of the window and takes none: it never recognises a gesture, so buttons,
/// scrolling and drags work as if it were not there.
final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onTouch: ((CGPoint, Bool) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onTouch?(touch.location(in: view), false) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { onTouch?(touch.location(in: view), true) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}
