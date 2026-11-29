import SwiftUI
import UIKit

/// The small robot that leads through the introduction. It is drawn from plain shapes, so
/// it needs no picture file and looks like nobody's trademark.
struct Robot: View {
    /// The width of the head; everything else follows from it.
    var size: CGFloat = 120
    /// 0 = both arms down; 1 = the right arm up.
    var arm: CGFloat = 0
    /// 1 = standing; less = pressed together by a landing.
    var squash: CGFloat = 1
    var eyesOpen = true

    private static let shell = Color(red: 0.80, green: 0.84, blue: 0.88)
    private static let dark = Color(red: 0.36, green: 0.40, blue: 0.46)
    private static let face = Color(red: 0.07, green: 0.09, blue: 0.11)

    /// How high the robot stands for a given size.
    static func height(size: CGFloat) -> CGFloat {
        return size / 8 * 15.2
    }

    var body: some View {
        let u = size / 8
        return VStack(spacing: 0) {
            Circle()
                .fill(AppColors.accent)
                .frame(width: u * 1.2, height: u * 1.2)
            Rectangle()
                .fill(Robot.dark)
                .frame(width: u * 0.35, height: u * 1.2)
            ZStack {
                RoundedRectangle(cornerRadius: u * 1.4, style: .continuous)
                    .fill(Robot.shell)
                RoundedRectangle(cornerRadius: u * 0.9, style: .continuous)
                    .fill(Robot.face)
                    .padding(u * 0.8)
                HStack(spacing: u * 1.5) {
                    eye(u)
                    eye(u)
                }
            }
            .frame(width: u * 8, height: u * 5.4)
            Rectangle()
                .fill(Robot.dark)
                .frame(width: u * 2, height: u * 0.5)
            ZStack {
                Capsule()
                    .fill(Robot.dark)
                    .frame(width: u * 1.2, height: u * 3.8)
                    .offset(x: -u * 4.1, y: u * 0.2)
                Capsule()
                    .fill(Robot.dark)
                    .frame(width: u * 1.2, height: u * 3.8)
                    .rotationEffect(.degrees(Double(arm) * -145), anchor: .top)
                    .offset(x: u * 4.1, y: u * 0.2)
                RoundedRectangle(cornerRadius: u * 1.2, style: .continuous)
                    .fill(Robot.shell)
                    .frame(width: u * 6.6, height: u * 4.6)
                RoundedRectangle(cornerRadius: u * 0.4, style: .continuous)
                    .fill(Robot.face)
                    .frame(width: u * 3.2, height: u * 1.3)
                    .offset(y: -u * 0.6)
                HStack(spacing: u * 0.5) {
                    Circle().fill(AppColors.accent).frame(width: u * 0.5, height: u * 0.5)
                    Circle().fill(HomeStyle.gold).frame(width: u * 0.5, height: u * 0.5)
                    Circle().fill(Color.red).frame(width: u * 0.5, height: u * 0.5)
                }
                .offset(y: -u * 0.6)
            }
            .frame(width: u * 9.6, height: u * 4.6)
            HStack(spacing: u * 1.4) {
                RoundedRectangle(cornerRadius: u * 0.4).fill(Robot.dark).frame(width: u * 1.6, height: u * 2.3)
                RoundedRectangle(cornerRadius: u * 0.4).fill(Robot.dark).frame(width: u * 1.6, height: u * 2.3)
            }
        }
        .scaleEffect(x: 1 + (1 - squash) * 0.45, y: squash, anchor: .bottom)
        .accessibilityHidden(true)
    }

    private func eye(_ u: CGFloat) -> some View {
        return Capsule()
            .fill(AppColors.accent)
            .frame(width: u * 1.2, height: eyesOpen ? u * 1.6 : u * 0.25)
    }
}

/// A rack of the server room: a dark cabinet with rows of small lights.
private struct Rack: View {
    /// How many of its lights are on (green); the others are dim.
    let lit: Int
    let width: CGFloat
    let height: CGFloat

    private static let rows = 6

    var body: some View {
        VStack(spacing: height * 0.035) {
            ForEach(0..<Rack.rows, id: \.self) { row in
                HStack(spacing: width * 0.07) {
                    Circle()
                        .fill(row < lit ? AppColors.accent : Color(white: 0.25))
                        .frame(width: width * 0.09, height: width * 0.09)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(white: 0.20))
                        .frame(height: height * 0.035)
                }
                .padding(.horizontal, width * 0.1)
                .frame(height: height * 0.11)
                .background(Color(white: 0.11))
                .cornerRadius(4)
            }
        }
        .padding(width * 0.07)
        .frame(width: width, height: height)
        .background(Color(white: 0.06))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(white: 0.24), lineWidth: 1))
        .cornerRadius(8)
        .accessibilityHidden(true)
    }
}

/// The first thing a new user sees: a dark stage, a spotlight, the robot drops into it,
/// a server room comes up around it, it plugs a cable in, a terminal opens and the robot
/// offers a look around. Every step can be felt in the hand. With Reduce Motion the scene
/// stands there complete.
struct IntroScene: View {
    /// The user wants the look around.
    let start: () -> Void
    let skip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 dark, 1 spotlight, 2 the robot landed, 3 the racks stand, 4 the cable is in,
    /// 5 the terminal is open, 6 the robot speaks and the keys show.
    @State private var phase = 0
    /// 0 = the robot is above the screen, 1 = on the floor.
    @State private var drop: CGFloat = 0
    @State private var squash: CGFloat = 1
    @State private var arm: CGFloat = 0
    @State private var cable: CGFloat = 0
    @State private var lights = 0
    @State private var typed = ""
    @State private var eyesOpen = true

    private static let greeting = "Welcome to TN5250"

    var body: some View {
        GeometryReader { geo in
            stage(geo.size)
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear(perform: play)
    }

    private func stage(_ size: CGSize) -> some View {
        let wide = size.width > 700
        let floor = size.height * (size.height < 500 ? 0.66 : 0.60)
        let robot: CGFloat = min(wide ? 150 : 104, size.height * 0.2)
        let robotHigh = Robot.height(size: robot)
        let rackWide = min(size.width * 0.2, 150)
        let rackHigh = rackWide * 2.1
        let rackX = min(size.width * 0.36, 300)
        let screenWide = min(size.width * 0.62, 340)
        let away = (1 - drop) * (floor + robotHigh)
        return ZStack {
            // The spotlight: a cone of light from above and its pool on the floor.
            SpotCone()
                .fill(LinearGradient(colors: [Color.white.opacity(0.0), Color.white.opacity(0.13)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: robot * 3.4, height: floor)
                .position(x: size.width / 2, y: floor / 2)
                .opacity(phase >= 1 ? 1 : 0)
            Ellipse()
                .fill(RadialGradient(colors: [Color.white.opacity(0.26), Color.white.opacity(0.0)],
                                     center: .center, startRadius: 2, endRadius: robot * 1.7))
                .frame(width: robot * 3.4, height: robot * 0.9)
                .position(x: size.width / 2, y: floor)
                .opacity(phase >= 1 ? 1 : 0)

            // The server room.
            Rack(lit: phase >= 4 ? lights : 0, width: rackWide, height: rackHigh)
                .position(x: size.width / 2 - rackX, y: floor - rackHigh / 2)
                .offset(x: phase >= 3 ? 0 : -size.width * 0.5)
                .opacity(phase >= 3 ? 1 : 0)
            Rack(lit: phase >= 4 ? lights : 0, width: rackWide, height: rackHigh)
                .position(x: size.width / 2 + rackX, y: floor - rackHigh / 2)
                .offset(x: phase >= 3 ? 0 : size.width * 0.5)
                .opacity(phase >= 3 ? 1 : 0)
            Rectangle()
                .fill(Color(white: 0.22))
                .frame(width: size.width, height: 1)
                .position(x: size.width / 2, y: floor)
                .opacity(phase >= 3 ? 1 : 0)

            // The cable from the robot's hand to the rack on the right.
            Cable(from: CGPoint(x: size.width / 2 + robot * 0.62, y: floor - robotHigh * 0.52),
                  to: CGPoint(x: size.width / 2 + rackX - rackWide / 2, y: floor - rackHigh * 0.3))
                .trim(from: 0, to: cable)
                .stroke(HomeStyle.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Robot(size: robot, arm: arm, squash: squash, eyesOpen: eyesOpen)
                .position(x: size.width / 2, y: floor - robotHigh / 2 - away)

            // The terminal that opens above the robot.
            terminal(width: screenWide)
                .scaleEffect(phase >= 5 ? 1 : 0.2)
                .opacity(phase >= 5 ? 1 : 0)
                .position(x: size.width / 2, y: max(70, floor - robotHigh - 74))

            VStack(spacing: 14) {
                Spacer()
                Text("Hi. Want a quick look around? It takes a minute, and nothing connects anywhere.")
                    .font(.body)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color(white: 0.14))
                    .cornerRadius(14)
                HStack(spacing: 12) {
                    Button("Skip") {
                        Haptics.tap()
                        skip()
                    }
                    .foregroundColor(Color(white: 0.7))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    Button {
                        Haptics.tick()
                        start()
                    } label: {
                        Text("Show me around")
                            .font(.headline)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(AppColors.accent)
                            .foregroundColor(.black)
                            .cornerRadius(12)
                    }
                }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 24)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
            .opacity(phase >= 6 ? 1 : 0)
            .offset(y: phase >= 6 ? 0 : 24)

            // Skip is there from the first moment, small, for whoever has seen it.
            VStack {
                HStack {
                    Spacer()
                    Button("Skip") { skip() }
                        .font(.subheadline)
                        .foregroundColor(Color(white: 0.55))
                        .padding(16)
                }
                Spacer()
            }
            .opacity(phase >= 6 ? 0 : 1)
        }
    }

    private func terminal(width: CGFloat) -> some View {
        let green = Color(red: 0.14, green: 0.85, blue: 0.19)
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "Sign On")
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, alignment: .center)
            Text(verbatim: "System . . : DEMO")
                .foregroundColor(green)
            Text(verbatim: typed + (phase >= 5 ? Flair.block : ""))
                .foregroundColor(Color(red: 0.25, green: 0.88, blue: 0.88))
        }
        .font(.system(size: 13, design: .monospaced))
        .lineLimit(1)
        .padding(10)
        .frame(width: width, alignment: .leading)
        .background(Color.black)
        .cornerRadius(8)
        .padding(4)
        .background(Color(white: 0.17))
        .cornerRadius(11)
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color(white: 0.34), lineWidth: 1))
        .accessibilityHidden(true)
    }

    /// Runs the scene. TN5250_UITEST_INTRO=n shows it as it stands after step n (pictures).
    private func play() {
        if let frozen = ProcessInfo.processInfo.environment["TN5250_UITEST_INTRO"] {
            set(Int(frozen) ?? 6)
            return
        }
        if reduceMotion {
            set(6)
            return
        }
        at(0.4) {
            withAnimation(.easeOut(duration: 0.5)) { phase = 1 }
        }
        at(1.1) {
            withAnimation(.easeIn(duration: 0.5)) { drop = 1 }
        }
        at(1.6) {
            Haptics.thud()
            phase = 2
            withAnimation(.easeOut(duration: 0.08)) { squash = 0.72 }
        }
        at(1.7) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { squash = 1 }
        }
        at(2.0) {
            withAnimation(.easeInOut(duration: 0.12)) { eyesOpen = false }
        }
        at(2.2) {
            withAnimation(.easeInOut(duration: 0.12)) { eyesOpen = true }
        }
        at(2.5) {
            Haptics.tick()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { phase = 3 }
        }
        at(3.2) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { arm = 1 }
            withAnimation(.easeInOut(duration: 0.6)) { cable = 1 }
        }
        at(3.85) {
            Haptics.snap()
            phase = 4
        }
        for light in 1...6 {
            at(3.85 + Double(light) * 0.13) {
                Haptics.key()
                lights = light
            }
        }
        at(4.9) {
            Haptics.tick()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { phase = 5 }
            Flair.typeOut(IntroScene.greeting, every: 0.05, after: 0.3) { part in
                typed = part
            }
        }
        at(6.3) {
            Haptics.success()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
                phase = 6
                arm = 0.55
            }
        }
    }

    private func at(_ seconds: Double, _ run: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: run)
    }

    /// The scene as it stands after a step, without motion.
    private func set(_ step: Int) {
        phase = step
        drop = step >= 2 ? 1 : 0
        arm = step >= 6 ? 0.55 : (step >= 4 ? 1 : 0)
        cable = step >= 4 ? 1 : 0
        lights = step >= 4 ? 6 : 0
        typed = step >= 5 ? IntroScene.greeting : ""
    }
}

/// The cone of the spotlight: narrow at the top, as wide as its pool at the bottom.
private struct SpotCone: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - rect.width * 0.08, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.08, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A cable that hangs between two points.
private struct Cable: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        let sag = abs(to.x - from.x) * 0.35
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: max(from.y, to.y) + sag))
        return path
    }
}

/// The robot's line above a session of the built-in demo system: what to try next. It
/// moves on when the screen shows that the step was done.
struct TourBanner: View {
    @ObservedObject var model: TerminalModel
    /// Ends the look around; true when it was gone through to its last step.
    let finish: (Bool) -> Void
    @State private var stage = 0

    private static let lines: [String] = [
        "This is a sign-on screen. Type any user name, then press Enter in the row of keys below.",
        "You are in. Every menu option is a button: tap option 1 on the screen.",
        "A list. PgDn turns the page. Then type 5 in front of an order and press Enter.",
        "The order. F12 goes back: tap it on the screen or in the row of keys.",
        "F3 leaves the list. Two fingers enlarge the screen; holding a word copies it.",
        "That is a 5250 session. The demo stays on the home screen for another look.",
    ]

    private var last: Bool { return stage >= TourBanner.lines.count - 1 }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Robot(size: 30, arm: last ? 1 : 0)
                .frame(width: 40, height: Robot.height(size: 30))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Step \(min(stage + 1, TourBanner.lines.count)) of \(TourBanner.lines.count)")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(AppColors.accent)
                Text(verbatim: TourBanner.lines[min(stage, TourBanner.lines.count - 1)])
                    .font(.footnote)
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(last ? "Done" : "End") {
                Haptics.tap()
                finish(last)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(last ? AppColors.accent : Color(white: 0.24))
            .foregroundColor(last ? .black : .white)
            .cornerRadius(9)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.11))
        .overlay(Rectangle().fill(AppColors.accent).frame(height: 1), alignment: .bottom)
        .onChange(of: model.demoScene) { scene in
            advance(scene)
        }
        .animation(.easeInOut(duration: 0.2), value: stage)
    }

    /// A step is done when the screen it leads to stands.
    private func advance(_ scene: String) {
        let wanted: [String] = ["menu", "orders", "order", "orders", "menu"]
        guard stage < wanted.count, scene == wanted[stage] else { return }
        stage += 1
        Haptics.success()
    }
}

/// What the keys and the fingers do, in one page.
struct HelpView: View {
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.dismiss) private var dismiss

    private struct Topic: Identifiable {
        let id: String
        let icon: String
        let lines: [(String, String)]
    }

    private static let topics: [Topic] = [
        Topic(id: "The screen", icon: "hand.tap", lines: [
            ("Tap", "Puts the cursor there. A menu option or a function key label (F3=Exit) acts as a button."),
            ("Two fingers", "Pinch enlarges the screen; drag moves it while it is enlarged."),
            ("Hold a word", "Selects it. Move the finger for more, then Copy; Paste types the clipboard at the cursor."),
        ]),
        Topic(id: "The row of keys", icon: "keyboard", lines: [
            ("Enter", "Sends the screen to the system."),
            ("Tab / BkTab", "The next and the previous input field."),
            ("FldExit", "Clears the rest of the field and goes to the next one; needed in number fields."),
            ("Reset", "Frees the keyboard after an input error (the red X II in the status line)."),
            ("PgUp / PgDn", "The previous and the next page of a list."),
            ("Attn / SysRq", "The attention key and the system request menu."),
            ("Help", "The help text of the field or the message under the cursor."),
            ("F1 to F24", "The function keys. They can be hidden in the look of a connection."),
            ("Find", "Looks for a text on the screen, page after page."),
            ("Scan", "Reads a barcode with the camera and types it at the cursor."),
            ("Hide kbd", "Takes the keyboard away so the whole screen shows; Keyboard brings it back."),
        ]),
        Topic(id: "Sessions", icon: "rectangle.stack", lines: [
            ("The house", "Goes to the home screen; the session stays open and shows there as a card."),
            ("The tabs", "One per open session. A tap on the tab in front renames, disconnects or closes it."),
            ("Side by side", "On an iPad two sessions can stand beside each other."),
        ]),
        Topic(id: "Run SQL Scripts", icon: "cylinder.split.1x2", lines: [
            ("Play", "Runs the statement the cursor is in, or the selected text. Held down, it lists the statements."),
            ("Double play", "Runs every statement of the script."),
            ("The clock", "Every statement that ran, by day; a tap puts one back into the script."),
            ("CL: and QSH:", "A line that starts with CL: runs a command, with QSH: a shell line."),
        ]),
        Topic(id: "Files (IFS)", icon: "folder", lines: [
            ("Tap a file", "Text opens as text (source in colours), tables as a grid, PDFs and pictures as documents."),
            ("Edit", "Changes a text file in place and saves it in its own code page."),
            ("+ and ...", "New folder and upload; download, rename and delete."),
        ]),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        dismiss()
                        // The page closes first; the session comes up when it is gone.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            sessions.openTour()
                        }
                    } label: {
                        Label("Open the demo system", systemImage: "play.rectangle")
                    }
                } footer: {
                    Text("A canned 5250 that needs no connection, with the robot's guide above the screen.")
                }
                ForEach(HelpView.topics) { topic in
                    Section {
                        ForEach(topic.lines, id: \.0) { line in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: line.0)
                                    .font(.subheadline.weight(.semibold))
                                Text(verbatim: line.1)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Label(topic.id, systemImage: topic.icon)
                    }
                }
                Section {
                    if let url = Feedback.issueURL() {
                        Link(destination: url) {
                            Label("Report a problem", systemImage: "exclamationmark.bubble")
                        }
                    }
                } footer: {
                    Text("Opens a new issue on GitHub with the version of the app and of iOS filled in. Nothing of your sessions is sent. A GitHub account is needed.")
                }
            }
            .navigationTitle("How it works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Reporting a problem: a new issue of the project with the facts a report needs.
enum Feedback {
    /// The page for a new issue; the body names the app, iOS and the kind of device.
    static func issueURL() -> URL? {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let body = """
        **What happened**


        **What I expected**


        **Steps**
        1.

        ---
        TN5250 \(version) (\(build)), iOS \(UIDevice.current.systemVersion), \(device)
        Host code page:
        """
        var parts = URLComponents(string: "https://github.com/DerKyberTakt/tn5250-ios/issues/new")
        parts?.queryItems = [URLQueryItem(name: "body", value: body)]
        return parts?.url
    }
}
