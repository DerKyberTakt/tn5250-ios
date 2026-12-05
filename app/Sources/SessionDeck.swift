import SwiftUI
import UIKit

/// Draws a 5250 screen into a picture: the card of an open session on the home screen shows
/// the screen the session stands on. The same cells and colours as the screen itself, without
/// what belongs to the hand (the selection, the find marks, the hotspot plates).
enum ScreenPainter {
    /// Width by height of a 24 x 80 screen in the terminal font: the shape of a card's picture.
    static let aspect: CGFloat = {
        let probe = UIFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let width = ("M" as NSString).size(withAttributes: [.font: probe]).width * 80
        let height = probe.lineHeight * 24
        return height > 0 ? width / height : 1.68
    }()

    /// The screen as a picture that is `width` points wide.
    static func image(_ state: ScreenState, style: StyleSettings, width: CGFloat) -> UIImage {
        let palette = Palette.of(style)
        let cols = max(state.cols, 1)
        let rows = max(state.rows, 1)
        let weight: UIFont.Weight = style.boldText ? .semibold : .regular
        let probe = UIFont.monospacedSystemFont(ofSize: 10, weight: weight)
        let w10 = ("M" as NSString).size(withAttributes: [.font: probe]).width
        let h10 = probe.lineHeight
        let size = max(2, width / CGFloat(cols) / w10 * 10)
        let font = UIFont.monospacedSystemFont(ofSize: size, weight: weight)
        let cellW = w10 * size / 10
        let cellH = h10 * size / 10
        let bounds = CGSize(width: max(1, width), height: max(1, (cellH * CGFloat(rows)).rounded(.up)))
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = true
        // Small characters on a card that is scaled and turned: three pixels a point also
        // where the display has two (an iPad), or the picture looks coarse.
        format.scale = max(format.scale, 3)
        return UIGraphicsImageRenderer(size: bounds, format: format).image { context in
            let ctx = context.cgContext
            ctx.setFillColor(palette.background.cgColor)
            ctx.fill(CGRect(origin: .zero, size: bounds))
            GuiPainter.draw(state.gui, in: ctx,
                            layout: GuiPainter.Layout(originX: 0, originY: 0, cellW: cellW, cellH: cellH, font: font),
                            palette: palette)
            let count = min(rows * cols, state.cells.count / ScreenState.cellBytes)
            if count == 0 { return }
            let background = palette.background
            state.cells.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for i in 0..<count {
                    let o = i * ScreenState.cellBytes
                    let flags = raw[o + 5]
                    if flags & 0x01 != 0 { continue } // the attribute byte
                    if raw[o + 7] & 0x01 != 0 { continue } // a control is drawn in place of this cell
                    let reverse = flags & 0x08 != 0
                    let underline = flags & 0x10 != 0
                    let nondisplay = flags & 0x80 != 0
                    if flags & 0x02 != 0 && flags & 0x04 == 0 { continue } // a null outside a field
                    let code = UInt32(raw[o]) | UInt32(raw[o + 1]) << 8 | UInt32(raw[o + 2]) << 16 | UInt32(raw[o + 3]) << 24
                    let color = palette.color(Int(raw[o + 4]))
                    let x = CGFloat(i % cols) * cellW
                    let y = CGFloat(i / cols) * cellH
                    if reverse && !nondisplay {
                        ctx.setFillColor(color.cgColor)
                        ctx.fill(CGRect(x: x, y: y, width: cellW, height: cellH))
                    }
                    if underline {
                        ctx.setFillColor(color.cgColor)
                        ctx.fill(CGRect(x: x, y: y + cellH - 1, width: cellW, height: 0.5))
                    }
                    // What a field hides (a password) stays hidden in the picture too.
                    if nondisplay || code == 0x20 || code == 0 { continue }
                    guard let scalar = Unicode.Scalar(code) else { continue }
                    (String(Character(scalar)) as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                        .font: font,
                        .foregroundColor: reverse ? background : color,
                    ])
                }
            }
        }
    }
}

/// How a connection stands: no session, one that is connecting, one that is connected, or
/// one whose connection ended. The ring of a card on the home screen has its colour.
enum LinkState {
    case idle, connecting, connected, lost

    var color: Color {
        switch self {
        case .idle: return Color(white: 0.30)
        case .connecting: return .yellow
        case .connected: return AppColors.accent
        case .lost: return .red
        }
    }

    var word: String {
        switch self {
        case .idle: return "No session"
        case .connecting: return "Connecting"
        case .connected: return "Connected"
        case .lost: return "Disconnected"
        }
    }

    static func of(_ model: TerminalModel) -> LinkState {
        if model.connecting || model.waitingForOwner { return .connecting }
        return model.status.connected ? .connected : .lost
    }
}

/// One open session as a card: its letter and name, how it stands, and the screen it is on.
struct SessionCard: View {
    @ObservedObject var model: TerminalModel
    let width: CGFloat
    /// The card in front of the deck: it has the key that closes the session.
    let front: Bool
    let close: () -> Void
    @State private var picture: UIImage?

    static let barHeight: CGFloat = 34

    static func height(width: CGFloat) -> CGFloat {
        return barHeight + (width / ScreenPainter.aspect).rounded()
    }

    private var link: LinkState { return LinkState.of(model) }

    /// Beside the name: the device name of a connected session (the ring says it is
    /// connected), else how the session stands.
    private var note: String {
        return link == .connected ? model.status.device : link.word
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 0) {
            bar
            screen
        }
        .frame(width: width)
        .background(Color(white: 0.12))
        .clipShape(shape)
        .overlay(shape.stroke(link.color, lineWidth: 2))
        .shadow(color: Color.black.opacity(0.55), radius: 10, x: 0, y: 5)
        .onAppear(perform: draw)
        .onChange(of: model.screen.cells) { _ in draw() }
        .onChange(of: model.profile.style) { _ in draw() }
        // The card got another width (the device was turned, the window resized): a picture
        // made for the old one would be stretched.
        .onChange(of: width) { _ in draw() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Session " + model.letter + ", " + model.title + ", " + link.word))
        .accessibilityAddTraits(.isButton)
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Text(verbatim: model.letter)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(white: 0.32))
                .cornerRadius(4)
            Text(verbatim: model.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if !note.isEmpty {
                Text(verbatim: note)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(link.color)
                    .lineLimit(1)
            }
            if front {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 30, height: SessionCard.barHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(Color(white: 0.75))
                .accessibilityLabel("Close session")
            }
        }
        .foregroundColor(.white)
        .padding(.leading, 10)
        .padding(.trailing, front ? 2 : 10)
        .frame(height: SessionCard.barHeight)
    }

    private var screen: some View {
        ZStack {
            Color(uiColor: Palette.of(model.profile.style).background)
            if let picture = picture {
                Image(uiImage: picture)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
            if link != .connected {
                Color.black.opacity(0.55)
                Text(verbatim: link.word)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(link.color)
            }
        }
        .frame(width: width, height: (width / ScreenPainter.aspect).rounded())
    }

    private func draw() {
        picture = ScreenPainter.image(model.screen, style: model.profile.style, width: width)
    }
}

/// The open sessions as a deck of cards: the one in front shows whole, the others lie folded
/// behind it to both sides. A swipe goes through the deck, card by card; past the last card
/// the deck gives a little and springs back. A tap on the card in front goes back into its
/// session, a tap on another card brings that one to the front.
struct SessionDeck: View {
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let cardWidth: CGFloat
    /// The index of the card in front.
    @State private var front = 0
    /// How far the finger has moved the deck, in points.
    @State private var drag: CGFloat = 0
    @State private var closing: TerminalModel?

    private var models: [TerminalModel] { return sessions.sessions }

    /// How far apart two cards next to each other lie.
    private var step: CGFloat { return cardWidth * 0.52 }

    /// Where the deck stands: the index of the card in front, moved by the finger. Past
    /// either end it follows the finger only a third of the way.
    private var position: CGFloat {
        let raw = CGFloat(front) - drag / max(step, 1)
        let last = CGFloat(max(models.count - 1, 0))
        if raw < 0 { return raw * 0.32 }
        if raw > last { return last + (raw - last) * 0.32 }
        return raw
    }

    private var settle: Animation {
        return reduceMotion ? Animation.easeOut(duration: 0.15) : Animation.spring(response: 0.42, dampingFraction: 0.66)
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                ForEach(Array(models.enumerated()), id: \.element.id) { item in
                    card(item.element, index: item.offset)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: SessionCard.height(width: cardWidth) + 12)
            .contentShape(Rectangle())
            .gesture(swipe)
            if models.count > 1 {
                HStack(spacing: 6) {
                    ForEach(models.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == front ? AppColors.accent : Color(white: 0.35))
                            .frame(width: index == front ? 16 : 6, height: 6)
                    }
                }
                .animation(settle, value: front)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            // The session that was left is the card in front.
            if let active = sessions.active, let index = models.firstIndex(where: { $0.id == active.id }) {
                front = index
            }
        }
        .onChange(of: models.count) { count in
            front = min(front, max(count - 1, 0))
        }
        .confirmationDialog("Close this session?", isPresented: closingShown, titleVisibility: .visible) {
            Button("Disconnect and close", role: .destructive) {
                if let model = closing { sessions.close(model) }
                closing = nil
            }
            Button("Cancel", role: .cancel) { closing = nil }
        } message: {
            Text("The connection to the host ends. A job that is running there may be ended by the system.")
        }
    }

    private var closingShown: Binding<Bool> {
        return Binding(get: { closing != nil }, set: { shown in if !shown { closing = nil } })
    }

    private func card(_ model: TerminalModel, index: Int) -> some View {
        let distance = CGFloat(index) - position
        let away = abs(distance)
        let side: CGFloat = distance < 0 ? -1 : 1
        // The cards right next to the front lie a step away; the ones behind them close up.
        let shift = away <= 1 ? distance * step : side * (step + (away - 1) * step * 0.3)
        let turn = reduceMotion ? 0 : Double(max(-1, min(1, distance))) * -16
        return SessionCard(model: model, width: cardWidth, front: index == front, close: { close(model) })
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.5 * Double(min(away, 1))))
                    .allowsHitTesting(false)
            )
            .scaleEffect(1 - min(away, 2) * 0.13)
            .rotation3DEffect(.degrees(turn), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .offset(x: shift)
            .zIndex(Double(-away))
            .onTapGesture {
                if index == front {
                    Haptics.tap()
                    sessions.select(model)
                } else {
                    move(to: index)
                }
            }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                drag = value.translation.width
            }
            .onEnded { value in
                // A flick carries the deck on, but one card at a time.
                let thrown = CGFloat(front) - value.predictedEndTranslation.width / max(step, 1)
                var target = Int(thrown.rounded())
                target = min(max(target, front - 1), front + 1)
                target = min(max(target, 0), max(models.count - 1, 0))
                let moved = target != front
                withAnimation(settle) {
                    front = target
                    drag = 0
                }
                if moved { Haptics.tick() }
            }
    }

    private func move(to index: Int) {
        if index == front { return }
        Haptics.tick()
        withAnimation(settle) {
            front = index
            drag = 0
        }
    }

    private func close(_ model: TerminalModel) {
        if model.status.connected {
            closing = model
        } else {
            sessions.close(model)
        }
    }
}
