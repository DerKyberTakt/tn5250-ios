import SwiftUI

/// A checkbox look for `Toggle`: label on the left, a 30 pt glass box on the right.
/// Checking it fills the box with the accent colour, turns a conic ring once,
/// lets a soft bloom rise, draws the check mark and throws six small particles.
/// Nothing moves while the box is not touched.
struct PrismToggleStyle: ToggleStyle {
    init() {}

    func makeBody(configuration: Configuration) -> some View {
        return PrismToggleRow(configuration: configuration)
    }
}

/// The row itself. It is a separate view so it can keep its own animation state.
private struct PrismToggleRow: View {
    let configuration: ToggleStyleConfiguration

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringTurn: Double
    @State private var ringVisible: Bool
    @State private var bloom: Double
    @State private var check: CGFloat
    @State private var burst: Double = 0

    init(configuration: ToggleStyleConfiguration) {
        self.configuration = configuration
        let on = configuration.isOn
        _ringTurn = State(initialValue: on ? 360 : 0)
        _ringVisible = State(initialValue: on)
        _bloom = State(initialValue: on ? 1 : 0)
        _check = State(initialValue: on ? 1 : 0)
    }

    var body: some View {
        HStack(spacing: 12) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            box
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .onTapGesture {
            Haptics.tap()
            configuration.isOn.toggle()
        }
        .onChange(of: configuration.isOn) { newValue in
            apply(newValue)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(verbatim: configuration.isOn ? "On" : "Off"))
    }

    private var inkAnimation: Animation? {
        if reduceMotion { return nil }
        return .easeOut(duration: 0.2)
    }

    /// The 30 pt box with its bloom, ring, texture, check mark and particles.
    private var box: some View {
        let on = configuration.isOn
        return ZStack {
            Circle()
                .fill(AppColors.accent)
                .frame(width: 34, height: 34)
                .blur(radius: 10)
                .scaleEffect(0.6 + 0.5 * bloom)
                .opacity(0.55 * bloom)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AngularGradient(gradient: Gradient(colors: [
                    AppColors.accent,
                    AppColors.accent.opacity(0.05),
                    AppColors.accent,
                    AppColors.accent.opacity(0.05),
                    AppColors.accent
                ]), center: .center))
                .frame(width: 36, height: 36)
                .rotationEffect(.degrees(ringTurn))
                .opacity(ringVisible ? 0.6 : 0)
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(on ? AppColors.accent : Color.white.opacity(0.04))
                PrismDotGrid()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .opacity(on ? 0 : 0.14)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                PrismCheckShape()
                    .trim(from: 0, to: check)
                    .stroke(Color(white: 0.06), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 30, height: 30)
            }
            .frame(width: 30, height: 30)
            .animation(inkAnimation, value: on)
            PrismBurst(progress: burst)
                .allowsHitTesting(false)
        }
        .frame(width: 44, height: 44)
    }

    /// Moves the animation state to match the new value.
    private func apply(_ on: Bool) {
        if reduceMotion {
            ringVisible = on
            bloom = on ? 1 : 0
            check = on ? 1 : 0
            burst = 0
            return
        }
        if on {
            burst = 0
            ringVisible = true
            withAnimation(.easeInOut(duration: 1.2)) {
                ringTurn += 360
            }
            withAnimation(.easeOut(duration: 0.5)) {
                bloom = 1
            }
            withAnimation(.easeOut(duration: 0.25).delay(0.1)) {
                check = 1
            }
            withAnimation(.linear(duration: 0.62)) {
                burst = 1
            }
        } else {
            burst = 0
            withAnimation(.easeOut(duration: 0.2)) {
                bloom = 0
                ringVisible = false
            }
            withAnimation(.easeIn(duration: 0.12)) {
                check = 0
            }
        }
    }
}

/// The check mark, drawn as one open path so it can be trimmed on.
private struct PrismCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.68))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.34))
        return path
    }
}

/// A faint grid of tiny dots that gives the empty box some texture.
private struct PrismDotGrid: View {
    var body: some View {
        Canvas { context, size in
            var y: CGFloat = 2.5
            while y < size.height {
                var x: CGFloat = 2.5
                while x < size.width {
                    let dot = CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)
                    context.fill(Path(ellipseIn: dot), with: .color(.white))
                    x += 5
                }
                y += 5
            }
        }
    }
}

/// Six particles that fly outward from the box edge and fade.
/// It is animatable: `progress` runs from 0 to 1 over the whole burst.
private struct PrismBurst: View, Animatable {
    var progress: Double

    var animatableData: Double {
        get { return progress }
        set { progress = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { index in
                particle(index)
            }
        }
    }

    private func particle(_ index: Int) -> some View {
        let raw = (progress - Double(index) * 0.05) / 0.7
        let t = min(1, max(0, raw))
        let angle = Double(index) * (Double.pi / 3) + 0.3
        let radius = 15 + 8 * t
        let visible = progress > 0 && progress < 1
        return Circle()
            .fill(AppColors.accent)
            .frame(width: 4, height: 4)
            .offset(x: CGFloat(cos(angle) * radius), y: CGFloat(sin(angle) * radius))
            .opacity(visible ? 1 - t : 0)
    }
}
