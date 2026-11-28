import SwiftUI

/// The small motions of the app's own screens: the roll between the home screen and the
/// connection editor, rows that spring in, a dot that pulses, text that types itself and
/// the little 5250 screen of the walkthrough. Everything here ends by itself (the pulse of
/// an open session is the one exception) and is left out when Reduce Motion is on.
enum Flair {
    /// The home screen showed its rows once in this start of the app.
    static var homeShown = false
    /// The title of the home screen typed itself once in this start of the app.
    static var titleTyped = false

    /// The block cursor of a terminal.
    static let block = "\u{2588}"

    /// A run for pictures (any TN5250_ variable): nothing types itself, so a picture never
    /// catches half a word.
    static var testRun: Bool {
        return ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("TN5250_") }
    }

    /// Types text one character at a time: update gets "T", "TN", "TN5" ... and at last all
    /// of it. No timer stays behind.
    static func typeOut(_ text: String, every interval: Double, after delay: Double = 0,
                     update: @escaping (String) -> Void) {
        let characters = Array(text)
        if characters.isEmpty {
            update("")
            return
        }
        for count in 1...characters.count {
            let part = String(characters[0..<count])
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + interval * Double(count)) {
                update(part)
            }
        }
    }

    /// A short pop: the value goes to peak at once and springs back to 1.
    static func pop(to peak: CGFloat, _ set: @escaping (CGFloat) -> Void) {
        withAnimation(.easeOut(duration: 0.08)) {
            set(peak)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) {
                set(1)
            }
        }
    }
}

/// The height of a view, measured in its background.
struct FlairHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// One face of the box that rolls between the home screen and the connection editor.
/// progress 0: the home screen is in front; 1: the editor is. The box turns backwards about
/// its horizontal axis: the top edge of the front face tips away and the next face comes up
/// from below, the two meeting at one edge.
struct RollFace: ViewModifier {
    enum Role {
        /// The face that leaves (the home screen on a narrow screen).
        case outgoing
        /// The face that arrives (the editor).
        case incoming
        /// The home screen behind the editor card of a wide screen: it only steps back.
        case backdrop
    }

    let progress: CGFloat
    let height: CGFloat
    let role: Role
    /// Reduce Motion: no turn, only a fade.
    let flat: Bool

    /// A face is never turned all the way onto its edge.
    private static let quarter: Double = 88

    private var angle: Double {
        if flat { return 0 }
        switch role {
        case .outgoing: return RollFace.quarter * Double(progress)
        case .incoming: return -RollFace.quarter * Double(1 - progress)
        case .backdrop: return 0
        }
    }

    private var anchor: UnitPoint {
        return role == .incoming ? .top : .bottom
    }

    private var shift: CGFloat {
        if flat { return 0 }
        switch role {
        case .outgoing: return -height * progress
        case .incoming: return height * (1 - progress)
        case .backdrop: return 0
        }
    }

    /// The face gets darker the further it is turned away.
    private var shade: Double {
        switch role {
        case .outgoing: return flat ? 0 : 0.6 * Double(progress)
        case .incoming: return flat ? 0 : 0.6 * Double(1 - progress)
        case .backdrop: return 0.55 * Double(progress)
        }
    }

    private var alpha: Double {
        if !flat { return 1 }
        switch role {
        case .outgoing: return Double(1 - progress)
        case .incoming: return Double(progress)
        case .backdrop: return 1
        }
    }

    private var scale: CGFloat {
        return role == .backdrop && !flat ? 1 - 0.04 * progress : 1
    }

    func body(content: Content) -> some View {
        content
            .overlay(Color.black.opacity(shade).ignoresSafeArea().allowsHitTesting(false))
            .scaleEffect(scale)
            .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), anchor: anchor, anchorZ: 0, perspective: 0.35)
            .offset(y: shift)
            .opacity(alpha)
    }
}

/// A row that comes in from a little below, each one a moment after the one before it.
struct StaggerIn: ViewModifier {
    let index: Int
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 16)
            .animation(.spring(response: 0.42, dampingFraction: 0.78).delay(Double(min(index, 8)) * 0.055), value: shown)
    }
}

/// A status dot. While it pulses a ring runs out from it; with Reduce Motion it stands still.
struct PulseDot: View {
    let color: Color
    var pulsing = true
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wave = false

    var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                Circle()
                    .stroke(color, lineWidth: 1.5)
                    .frame(width: size, height: size)
                    .scaleEffect(wave ? 2.4 : 1)
                    .opacity(wave ? 0 : 0.8)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: wave)
                    .onAppear {
                        // After the first layout, so that only the ring moves.
                        DispatchQueue.main.async { wave = true }
                    }
                    .onDisappear { wave = false }
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: the little 5250 screen of the walkthrough

/// A run of characters in one colour.
struct MockSegment {
    let text: String
    let color: Color
}

/// One line of the little screen.
struct MockLine: Identifiable {
    let id: Int
    var segments: [MockSegment]
    var centered = false
}

/// A small picture of a 5250 screen that is drawn from lines of text: the walkthrough
/// shows the answers on it as they are given.
struct MockScreen: View {
    let lines: [MockLine]
    let background: Color
    var bold = false
    var fontSize: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(lines) { line in
                MockScreen.text(line)
                    .font(.system(size: fontSize, weight: bold ? .bold : .regular, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: fontSize * 1.25, alignment: line.centered ? .center : .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(background)
        .cornerRadius(7)
        .padding(5)
        .background(Color(white: 0.17))
        .cornerRadius(11)
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(Color(white: 0.32), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }

    private static func text(_ line: MockLine) -> Text {
        var out = Text(verbatim: "")
        for segment in line.segments {
            out = out + Text(verbatim: segment.text).foregroundColor(segment.color)
        }
        return out
    }
}

/// The padlock on the little screen: it snaps shut when the connection is encrypted.
struct LockBadge: View {
    let closed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1

    var body: some View {
        Image(systemName: closed ? "lock.fill" : "lock.open.fill")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(closed ? AppColors.accent : Color(white: 0.6))
            .frame(width: 30, height: 30)
            .background(Color(white: 0.1))
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(closed ? AppColors.accent : Color(white: 0.35), lineWidth: 1.5)
            )
            .scaleEffect(scale)
            .onChange(of: closed) { _ in
                if !reduceMotion {
                    Flair.pop(to: 1.45) { value in scale = value }
                }
            }
            .accessibilityHidden(true)
    }
}

/// One step of the walkthrough in its progress line: it fills from the left.
struct StepPill: View {
    let filled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color(white: 0.25))
            Capsule()
                .fill(AppColors.accent)
                .scaleEffect(x: filled ? 1 : 0, y: 1, anchor: .leading)
        }
        .frame(height: 4)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.7), value: filled)
    }
}

/// A handful of green blocks that fly apart once: the end of the walkthrough.
struct Burst: View {
    let fired: Bool

    private static let count = 16

    var body: some View {
        ZStack {
            ForEach(0..<Burst.count, id: \.self) { index in
                piece(index)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func piece(_ index: Int) -> some View {
        let turn: Double = Double(index) / Double(Burst.count) * 2 * Double.pi + (index % 2 == 0 ? 0.2 : -0.1)
        let reach: CGFloat = index % 3 == 0 ? 130 : (index % 3 == 1 ? 95 : 165)
        let side: CGFloat = index % 2 == 0 ? 8 : 5
        let x: CGFloat = CGFloat(cos(turn)) * reach
        let y: CGFloat = CGFloat(sin(turn)) * reach * 0.6
        return RoundedRectangle(cornerRadius: 1.5)
            .fill(AppColors.accent)
            .frame(width: side, height: side)
            .offset(x: fired ? x : 0, y: fired ? y : 0)
            .opacity(fired ? 0 : 0.9)
    }
}

/// A key as the key bar shows it; it gives a little when it is pressed.
struct KeyCapStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium, design: .monospaced))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(configuration.isPressed ? AppColors.accent : Color(white: 0.22))
            .foregroundColor(configuration.isPressed ? .black : .white)
            .cornerRadius(8)
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
