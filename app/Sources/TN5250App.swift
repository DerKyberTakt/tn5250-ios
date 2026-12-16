import GameController
import SwiftUI

@main
struct TN5250App: App {
    @StateObject private var store = AppStore()
    @StateObject private var sessions = SessionManager()
    @StateObject private var posture = DeskPosture()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(sessions)
                .environmentObject(posture)
                .preferredColorScheme(.dark)
                .tint(AppColors.accent)
        }
    }
}

/// First start: the robot's introduction and its look around the demo system, then the
/// setup questions. After that: the home screen, or the sessions when one is in front.
struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @EnvironmentObject var posture: DeskPosture
    @Environment(\.scenePhase) private var scenePhase
    @State private var hooksApplied = false
    @State private var showCodePages = false
    @State private var showKeyboards = false
    @State private var samplePage = 37
    /// TN5250_UITEST_MOTION=prism|breadcrumb|glass|lens|reveal shows one of the moving pieces
    /// by itself (pictures in CI).
    private let motionPage = ProcessInfo.processInfo.environment["TN5250_UITEST_MOTION"]

    var body: some View {
        Group {
            if let page = motionPage {
                MotionGallery(page: page)
            } else if !sessions.sessions.isEmpty && !sessions.showingHome {
                SessionContainer()
            } else if !store.introSeen {
                // The robot's introduction; "Show me around" opens the demo system.
                IntroScene(start: {
                    store.introSeen = true
                    sessions.openTour()
                }, skip: {
                    store.introSeen = true
                })
            } else if !store.onboarded {
                OnboardingView()
            } else {
                HomeView()
            }
        }
        .background(SizeProbeLayer())
        .background(FoldProbe(posture: posture).allowsHitTesting(false))
        .onAppear(perform: applyTestHooks)
        .onChange(of: scenePhase) { phase in
            // Inactive is only a pause (the app switcher, a system sheet): nothing to do.
            if phase == .background {
                sessions.appLeft()
            } else if phase == .active {
                sessions.appReturned(store: store)
                keepAwake()
            }
        }
        .onChange(of: sessions.showingHome) { _ in keepAwake() }
        .onChange(of: sessions.sessions.count) { _ in keepAwake() }
        .onChange(of: store.keepAwake) { _ in keepAwake() }
        .fullScreenCover(item: $sessions.tool) { target in
            ToolHost(target: target)
                .preferredColorScheme(.dark)
                .tint(AppColors.accent)
        }
        .sheet(isPresented: $showCodePages) {
            NavigationStack {
                CodePageList(codePage: $samplePage)
            }
        }
        .sheet(isPresented: $showKeyboards) {
            NavigationStack {
                Form {
                    Section {
                        KeyboardChoices()
                    } header: {
                        Text("Keyboard")
                    }
                }
            }
            .environmentObject(store)
            .preferredColorScheme(.dark)
        }
        .sheet(item: $sessions.toolRequest) { request in
            ToolSignOnSheet(request: request) { target in
                // The sheet closes first; the tool comes up when it is gone.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    sessions.tool = target
                }
            }
        }
    }

    /// The device stays unlocked while a session is in front, when the setting asks for it.
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = store.keepAwake && store.onboarded
            && !sessions.showingHome && !sessions.sessions.isEmpty
    }

    /// Test variables for simulator runs in CI (a run with any TN5250_ variable keeps
    /// nothing): TN5250_UITEST_SEED fills the home screen with sample connections;
    /// TN5250_UITEST_DEMO=menu|source opens a built-in screen (no host);
    /// TN5250_AUTOCONNECT=host[:port][,host[:port]] opens a session per entry
    /// (as a 27x132 terminal with TN5250_UITEST_WIDE; TN5250_UITEST_SPLIT shows two of
    /// them side by side); TN5250_UITEST_DEMO=window opens the built-in enhanced screen;
    /// TN5250_UITEST_TOOL=sql|history|text|grid|dump|cl|doc opens a tool with a sample (no
    /// host). TN5250_UITEST_DEMO takes several screens, split by a comma: one session each,
    /// of the sample connections when the home screen is seeded. TN5250_UITEST_HOME then
    /// shows the home screen in front of them; =lost adds a session whose connection failed.
    private func applyTestHooks() {
        if hooksApplied { return }
        hooksApplied = true
        let env = ProcessInfo.processInfo.environment
        if env["TN5250_UITEST_SEED"] != nil {
            store.connections = RootView.sampleConnections()
            store.onboarded = true
        }
        // TN5250_UITEST_CODEPAGE opens the list of host code pages (pictures in CI).
        if env["TN5250_UITEST_CODEPAGE"] != nil {
            store.onboarded = true
            showCodePages = true
        }
        // TN5250_UITEST_KEYBOARD=fn|fnpage is the keyboard with function keys (fnpage with
        // those in front), anything else the plain one; TN5250_UITEST_KEYBOARDS opens the
        // list of keyboards (pictures in CI).
        if let kind = env["TN5250_UITEST_KEYBOARD"] {
            store.keyboardLayout = kind == "system" ? .system : (kind.hasPrefix("fn") ? .function : .classic)
        }
        // TN5250_UITEST_LANDSCAPE turns the device on its side (pictures in CI).
        if env["TN5250_UITEST_LANDSCAPE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                for scene in UIApplication.shared.connectedScenes {
                    if let window = scene as? UIWindowScene {
                        window.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                    }
                }
            }
        }
        if env["TN5250_UITEST_KEYBOARDS"] != nil {
            store.onboarded = true
            store.keyboardLayout = .function
            showKeyboards = true
        }
        if let kinds = env["TN5250_UITEST_DEMO"] {
            store.onboarded = true
            for (index, kind) in kinds.split(separator: ",").enumerated() {
                var profile = ConnectionProfile()
                profile.name = "Demo"
                profile.host = "demo"
                if index < store.connections.count { profile = store.connections[index] }
                sessions.openDemo(profile, kind: String(kind))
            }
            if let home = env["TN5250_UITEST_HOME"] {
                if home == "lost", let last = store.connections.last {
                    // A session nothing answers: its connection fails at once.
                    var gone = last
                    gone.host = "127.0.0.1"
                    gone.port = 9
                    gone.savePassword = false
                    sessions.open(gone, store: store)
                }
                sessions.activeID = sessions.sessions.first?.id
                sessions.showingHome = true
            }
        }
        if let sample = env["TN5250_UITEST_TOOL"], !sample.isEmpty {
            store.onboarded = true
            var profile = ConnectionProfile()
            profile.name = "Demo"
            profile.host = "demo"
            // The cover comes up when the first screen stands.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                sessions.tool = ToolTarget(kind: sample == "sql" || sample == "history" ? .sql : .files, profile: profile,
                                           user: "", password: "", sample: sample)
            }
        }
        if let targets = env["TN5250_AUTOCONNECT"], !targets.isEmpty {
            store.onboarded = true
            for (index, target) in targets.split(separator: ",").enumerated() {
                let parts = target.split(separator: ":")
                guard let host = parts.first else { continue }
                var profile = ConnectionProfile()
                profile.host = String(host)
                profile.port = parts.count > 1 ? Int(parts[1]) ?? 23 : 23
                profile.name = index == 0 ? "" : "Session \(index + 1)"
                if index == 1 { profile.style.theme = .midnight }
                profile.wide = env["TN5250_UITEST_WIDE"] != nil
                sessions.open(profile, store: store)
            }
            if env["TN5250_UITEST_SPLIT"] != nil && sessions.sessions.count > 1 {
                sessions.activeID = sessions.sessions.first?.id
                sessions.toggleSplit()
            }
        }
    }

    private static func sampleConnections() -> [ConnectionProfile] {
        var a = ConnectionProfile()
        a.name = "Production"
        a.host = "ibmi.example.com"
        a.tls = true
        a.port = 992
        a.user = "DEMO"
        a.savePassword = true
        a.lastUsed = Date()
        var b = ConnectionProfile()
        b.name = "Development"
        b.host = "dev.example.com"
        b.user = "DEMO"
        b.style.theme = .midnight
        var c = ConnectionProfile()
        c.name = "Warehouse"
        c.host = "10.0.0.20"
        c.style.theme = .paper
        var d = ConnectionProfile()
        d.host = "pub400.com"
        d.style.theme = .amber
        return [a, b, c, d]
    }
}

// MARK: sessions

/// The open sessions: a tab strip on top, the session in front below it. On a wide screen
/// two sessions can stand side by side; the one in front has the keyboard.
struct SessionContainer: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @EnvironmentObject var posture: DeskPosture
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var heightClass

    /// The session in front is shown as the old desk (see SessionView.desk): it has the
    /// whole window, and the switches under its screen stand in for the tabs.
    private var desk: Bool {
        return posture.deskOn(store.retroDesk, low: heightClass == .compact)
    }

    /// The two sessions to show, in tab order, when side by side is on and there is room.
    private var pair: [TerminalModel] {
        if desk { return [] }
        guard sizeClass == .regular, let front = sessions.active, let other = sessions.beside else { return [] }
        return sessions.sessions.filter { $0.id == front.id || $0.id == other.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !sessions.tight && !desk {
                SessionTabs()
            }
            if pair.count == 2 {
                HStack(spacing: 2) {
                    ForEach(pair) { model in
                        SessionPane(model: model, front: model.id == sessions.active?.id)
                            .id(model.id)
                    }
                }
                .background(Color(white: 0.25))
            } else if let model = sessions.active {
                SessionView(model: model)
                    .id(model.id)
            }
        }
        .background(backdrop.ignoresSafeArea())
    }

    /// What shows around the sessions. On the closed foldable iPhone the system keeps a
    /// column on the right for its clock: it takes the colour of the screen in front, so the
    /// session and the column are one surface. A dark screen only: the clock is white.
    private var backdrop: Color {
        guard posture.sideColumn(tall: heightClass == .regular), let model = sessions.active else { return .black }
        let color = Palette.of(model.profile.style).background
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let light = 0.299 * red + 0.587 * green + 0.114 * blue
        return light < 0.4 ? Color(uiColor: color) : .black
    }
}

/// One of two sessions side by side: a line on top says which one has the keyboard.
struct SessionPane: View {
    @ObservedObject var model: TerminalModel
    let front: Bool

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(front ? AppColors.accent : Color(white: 0.25))
                .frame(height: 2)
            SessionView(model: model, front: front)
        }
        .background(Color.black)
    }
}

struct SessionTabs: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        HStack(spacing: 6) {
            Button {
                sessions.showingHome = true
            } label: {
                Image(systemName: "house.fill")
                    .font(.system(size: 16))
                    .frame(width: 40, height: 34)
                    .background(Color(white: 0.16))
                    .foregroundColor(.white)
                    .cornerRadius(8)
            }
            .accessibilityLabel("Home")
            if let model = sessions.active {
                // The tools of the connection in front: they use its host servers.
                Menu {
                    Button {
                        sessions.openTool(.sql, profile: model.profile, store: store)
                    } label: {
                        Label(ToolKind.sql.title, systemImage: ToolKind.sql.icon)
                    }
                    Button {
                        sessions.openTool(.files, profile: model.profile, store: store)
                    } label: {
                        Label(ToolKind.files.title, systemImage: ToolKind.files.icon)
                    }
                } label: {
                    Image(systemName: ToolKind.sql.icon)
                        .font(.system(size: 16))
                        .frame(width: 40, height: 34)
                        .background(Color(white: 0.16))
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .accessibilityLabel("Tools")
            }
            if sizeClass == .regular && sessions.sessions.count > 1 {
                // Two sessions side by side: a tap on a session, or on its tab, brings
                // the keyboard to it.
                Button {
                    sessions.toggleSplit()
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 16))
                        .frame(width: 40, height: 34)
                        .background(sessions.splitID != nil ? AppColors.accent : Color(white: 0.16))
                        .foregroundColor(sessions.splitID != nil ? .black : .white)
                        .cornerRadius(8)
                }
                .accessibilityLabel(sessions.splitID != nil ? "One session" : "Two sessions side by side")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sessions.sessions) { model in
                        SessionTab(model: model, selected: model.id == sessions.active?.id,
                                   beside: model.id == sessions.beside?.id)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(AppColors.bar)
    }
}

struct SessionTab: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @ObservedObject var model: TerminalModel
    let selected: Bool
    /// Shown beside the session in front (two sessions side by side).
    var beside = false
    @State private var confirmClose = false
    @State private var showMenu = false
    @State private var renaming = false
    @State private var newName = ""

    private var dot: Color {
        if model.connecting || model.waitingForOwner { return .yellow }
        return model.status.connected ? .green : .red
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(verbatim: model.letter)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color(white: selected ? 0.5 : 0.3))
                .cornerRadius(4)
            Text(verbatim: model.title)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .lineLimit(1)
            if !model.status.device.isEmpty {
                // The device name tells two sessions of one connection apart.
                Text(verbatim: model.status.device)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Color(white: 0.65))
                    .lineLimit(1)
            }
            Button {
                if model.status.connected {
                    confirmClose = true
                } else {
                    sessions.close(model)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
            }
            .foregroundColor(Color(white: 0.7))
            .accessibilityLabel("Close session")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .background(selected ? Color(white: 0.28) : Color(white: beside ? 0.2 : 0.14))
        .foregroundColor(.white)
        .cornerRadius(8)
        .contentShape(Rectangle())
        .onTapGesture {
            // A tap on the tab in front opens its menu; on another tab it brings that one up.
            if selected {
                showMenu = true
            } else {
                sessions.select(model)
            }
        }
        .confirmationDialog("Session " + model.letter, isPresented: $showMenu, titleVisibility: .visible) {
            Button("Rename session") {
                newName = model.customTitle
                renaming = true
            }
            if model.status.connected {
                Button("Disconnect") { model.disconnect() }
            } else {
                Button("Reconnect") { sessions.start(model, store: store) }
            }
            Button("Close session", role: .destructive) {
                if model.status.connected {
                    confirmClose = true
                } else {
                    sessions.close(model)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") {
                model.customTitle = newName.trimmingCharacters(in: .whitespaces)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The name on the tab. Leave it empty to use the connection's name.")
        }
        .confirmationDialog("Close this session?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Disconnect and close", role: .destructive) { sessions.close(model) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The connection to the host ends. A job that is running there may be ended by the system.")
        }
    }
}

/// One session: the find bar when it is open, the 5250 screen, the status line, the key bar.
struct SessionView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @EnvironmentObject var posture: DeskPosture
    @ObservedObject var model: TerminalModel
    /// False for the session that stands beside the one in front: it shows its screen,
    /// but the keyboard and the key bar belong to the other one until it is tapped.
    var front = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var showKeyboard = true
    @State private var showScanner = false
    @State private var finding = false
    @State private var findText = ""
    @State private var findIndex = 0
    @State private var findCount = 0
    @FocusState private var findFocused: Bool
    /// A keyboard is attached: iOS then shows none on the screen, and the key bar keeps the
    /// function keys.
    @State private var hardwareKeyboard = SessionView.keyboardAttached()
    /// The function key strip of an attached keyboard is folded away.
    @State private var stripMinimised = false
    /// The app's keyboard on its side shows its two rows of function keys (it is taller then).
    @State private var keyboardRows = false

    /// In a test run the answer is no: the key events of the test look like a keyboard.
    private static func keyboardAttached() -> Bool {
        // TN5250_UITEST_STRIP pretends one is attached (pictures in CI).
        if ProcessInfo.processInfo.environment["TN5250_UITEST_STRIP"] != nil { return true }
        return !TerminalCanvas.testHooks && GCKeyboard.coalesced != nil
    }

    /// A keyboard is attached and the strip is wanted: no keyboard on the screen, only the
    /// strip of function keys (the key bar stays when the connection hides the function keys).
    private var stripShown: Bool {
        return hardwareKeyboard && store.hardwareStrip && model.profile.style.showFunctionKeys
    }

    /// The session can take keys, from the screen or from a keyboard that is attached. The
    /// find bar has them while it is open, the scanner while its sheet is up, a tool while it
    /// covers the session.
    private var keysLive: Bool {
        return front && model.status.connected && !showScanner && !finding
            && sessions.tool == nil && sessions.toolRequest == nil
    }

    /// The keyboard is wanted and the session can take keys.
    private var keyboardUp: Bool {
        return keysLive && showKeyboard && !stripShown
    }

    /// One of the app's own keyboards stands at the foot of the session.
    private var dockUp: Bool {
        return store.keyboardLayout != .system && keyboardUp && !hardwareKeyboard
    }

    /// The room the app's keyboard has: the size classes decide, not the kind of device.
    private var keyboardShape: TerminalKeyboard.Shape {
        if heightClass == .compact { return .side }
        return sizeClass == .regular ? .roomy : .upright
    }

    /// The app's keyboard below the key bar. Its keys stay inside the safe area on both
    /// sides (on the closed foldable iPhone they reach under the column on the right); its
    /// colour goes on to the edges and the bottom of the window.
    private var keyboardDock: some View {
        let column = posture.sideColumn(tall: heightClass == .regular)
        let rows = keyboardRows && keyboardShape == .side && store.keyboardLayout == .function
        return KeyboardDock(model: model, kind: store.keyboardLayout, shape: keyboardShape, spanning: column,
                            functionRows: $keyboardRows)
            .frame(height: TerminalKeyboard.dockHeight(shape: keyboardShape, functionRows: rows))
            .ignoresSafeArea(.container, edges: .horizontal)
            .background(AppColors.bar.ignoresSafeArea(.container, edges: [.horizontal, .bottom]))
    }

    /// The keyboard on the screen is the app's own with function keys (no keyboard attached).
    private var ownFunctionKeys: Bool {
        return store.keyboardLayout == .function && keyboardUp && !hardwareKeyboard
    }

    /// The bar carries F1 to F24 unless the connection hides them, or the keyboard with
    /// function keys is up and has them on its Fn page. With a keyboard attached iOS shows no
    /// keyboard on screen, so the bar keeps them.
    private var barFunctionKeys: Bool {
        if !model.profile.style.showFunctionKeys { return false }
        return !ownFunctionKeys
    }

    /// An iPhone on its side with a keyboard on the screen: every row counts, so the status
    /// line and the tabs of the sessions step aside until the keyboard is hidden.
    private var tight: Bool {
        return heightClass == .compact && keyboardUp && !hardwareKeyboard
    }

    /// On the closed foldable iPhone the status line and the keys reach across under the
    /// column the system keeps on the right; the 5250 screen itself stays clear of it.
    private var sideEdges: Edge.Set {
        return posture.sideColumn(tall: heightClass == .regular) ? .trailing : []
    }

    /// A wide window with little height (the foldable iPhone open, lying on its long side:
    /// 951 x 669 points): with a keyboard up, the keys above it are one row instead of the
    /// panel of three, so the 5250 screen keeps its height.
    private var shortWindow: Bool {
        let height = posture.window.height
        return height > 0 && height < 720 && heightClass == .regular && keyboardUp && !hardwareKeyboard
    }

    private var keyBar: some View {
        KeyBar(model: model, showKeyboard: $showKeyboard, onScan: { showScanner = true }, onFind: openFind,
               functionKeys: barFunctionKeys, oneRow: shortWindow)
            .environmentObject(store)
            .environmentObject(sessions)
    }

    private var plainBody: some View {
        VStack(spacing: 0) {
            if !model.demoScene.isEmpty {
                TourBanner(model: model, finish: { done in
                    // Gone through to the end: the demo's card leaves the connections.
                    if done { store.demoDone = true }
                    sessions.close(model)
                })
            }
            if finding {
                findBar
            }
            ZStack {
                TerminalView(model: model, showKeyboard: keyboardUp, acceptKeys: keysLive,
                             keyboard: store.keyboardLayout,
                             find: finding ? findText : "", findIndex: findIndex,
                             onFindCount: { count in findCount = count },
                             front: front, onFront: { sessions.select(model) })
                if !model.status.connected {
                    SessionOverlay(model: model)
                }
                if TerminalCanvas.testHooks && front {
                    TestSwitches()
                }
            }
            .background(Color(uiColor: Palette.of(model.profile.style).background))
            .opacity(front ? 1 : 0.78)
            if !tight {
                StatusBar(model: model)
                    .ignoresSafeArea(.container, edges: sideEdges)
            }
            // The key bar is part of the session: the layout ends above the keyboard, so the
            // bar stands on top of it, or at the bottom when the keyboard is hidden.
            if front {
                if stripShown {
                    FunctionStrip(model: model, minimised: $stripMinimised)
                        .ignoresSafeArea(.container, edges: sideEdges)
                } else {
                    keyBar
                        .ignoresSafeArea(.container, edges: sideEdges)
                }
                if dockUp {
                    keyboardDock
                }
            }
        }
    }

    /// The session is shown as the old desk (see DeskMode): only the one in front.
    private var desk: Bool {
        return front && posture.deskOn(store.retroDesk, low: heightClass == .compact)
    }

    /// The lamp of the desk's monitor: green while the session is connected.
    private var lamp: Color {
        if model.connecting || model.waitingForOwner { return .yellow }
        return model.status.connected ? Color(red: 0.25, green: 0.85, blue: 0.35) : .red
    }

    /// The desk: the screen in its case on the part above the fold, the keyboard on the part
    /// below it. The keyboard of iOS stays away; a keyboard that is attached still types.
    private var deskBody: some View {
        GeometryReader { geo in
            let cut = DeskPosture.cut(fold: posture.across, area: geo.frame(in: .global),
                                      keyboard: RetroKeyboard.naturalHeight(width: geo.size.width))
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    if !model.demoScene.isEmpty {
                        TourBanner(model: model, finish: { done in
                            // Gone through to the end: the demo's card leaves the connections.
                            if done { store.demoDone = true }
                            sessions.close(model)
                        })
                    }
                    if finding {
                        findBar
                    }
                    RetroMonitor(glass: Color(uiColor: Palette.of(model.profile.style).background), screen: {
                        deskScreen
                    }, controls: {
                        deskControls
                    })
                }
                .frame(height: cut.top)
                Color.black.frame(height: cut.gap)
                RetroKeyboard(model: model, onFind: openFind, onScan: { showScanner = true })
                    .frame(height: max(0, geo.size.height - cut.top - cut.gap))
            }
        }
        .background(RetroColors.desk)
    }

    /// What the tube of the desk's monitor shows: the 5250 screen and its status line.
    private var deskScreen: some View {
        VStack(spacing: 0) {
            ZStack {
                TerminalView(model: model, showKeyboard: false, acceptKeys: keysLive,
                             keyboard: store.keyboardLayout,
                             find: finding ? findText : "", findIndex: findIndex,
                             onFindCount: { count in findCount = count },
                             front: front, onFront: { sessions.select(model) })
                if !model.status.connected {
                    SessionOverlay(model: model)
                }
            }
            StatusBar(model: model)
        }
    }

    /// The strip under the screen of the desk: the lamp, the name plate, and the switches
    /// that stand in for the tabs of the sessions (the sessions by their letters, the
    /// tools, the way home).
    private var deskControls: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(lamp)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1))
                .accessibilityHidden(true)
            DeskPlate()
            Spacer(minLength: 4)
            if model.onSignonScreen && model.hasSavedPassword {
                DeskSwitch(title: "Sign on", lit: true) { sessions.signOn(model, store: store) }
            }
            if sessions.sessions.count > 1 {
                ForEach(Array(sessions.sessions.prefix(6))) { other in
                    DeskSwitch(title: other.letter, lit: other.id == model.id) { sessions.select(other) }
                        .accessibilityLabel("Session " + other.letter)
                }
            }
            Menu {
                Button {
                    sessions.openTool(.sql, profile: model.profile, store: store)
                } label: {
                    Label(ToolKind.sql.title, systemImage: ToolKind.sql.icon)
                }
                Button {
                    sessions.openTool(.files, profile: model.profile, store: store)
                } label: {
                    Label(ToolKind.files.title, systemImage: ToolKind.files.icon)
                }
                if model.status.connected {
                    Button("Disconnect") { model.disconnect() }
                } else {
                    Button("Reconnect") { sessions.start(model, store: store) }
                }
            } label: {
                DeskSwitchFace(symbol: "ellipsis")
            }
            .accessibilityLabel("Tools")
            DeskSwitch(symbol: "house.fill") { sessions.showingHome = true }
                .accessibilityLabel("Home")
        }
    }

    var body: some View {
        Group {
            if desk {
                deskBody
            } else {
                plainBody
            }
        }
        .onAppear {
            if front { sessions.tight = tight }
        }
        .onChange(of: tight) { now in
            if front { sessions.tight = now }
        }
        .onDisappear {
            if front { sessions.tight = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
            hardwareKeyboard = SessionView.keyboardAttached()
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
            hardwareKeyboard = SessionView.keyboardAttached()
        }
        .sheet(isPresented: $showScanner) {
            ScannerSheet(model: model)
                .environmentObject(store)
                .environmentObject(sessions)
        }
        .onAppear {
            // TN5250_UITEST_FIND=text opens the find bar with that text (pictures in CI).
            if let text = ProcessInfo.processInfo.environment["TN5250_UITEST_FIND"], !finding {
                finding = true
                findText = text
            }
        }
    }

    private func openFind() {
        finding = true
        findIndex = 0
        findFocused = true
    }

    private func closeFind() {
        finding = false
        findFocused = false
        findText = ""
        findCount = 0
    }

    /// Find on screen: the text, where the current match stands, previous, next, close.
    /// A new screen is searched again, so a text can be followed page after page.
    private var findBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
            TextField("Find on screen", text: $findText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($findFocused)
                .submitLabel(.search)
                .onSubmit {
                    findIndex += 1
                    findFocused = true
                }
                .onChange(of: findText) { _ in findIndex = 0 }
            Text(verbatim: findCount == 0 ? (findText.isEmpty ? "" : "none") :
                "\(((findIndex % findCount) + findCount) % findCount + 1) of \(findCount)")
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(findCount == 0 && !findText.isEmpty ? .red : .secondary)
            Button {
                findIndex -= 1
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(findCount == 0)
            .accessibilityLabel("Previous match")
            Button {
                findIndex += 1
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(findCount == 0)
            .accessibilityLabel("Next match")
            Button {
                closeFind()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.secondary)
            }
            .accessibilityLabel("Close find")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.14))
    }
}

/// Shown over the screen while a session is not connected: progress, or what happened and
/// the way back.
struct SessionOverlay: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @ObservedObject var model: TerminalModel

    private var failed: Bool { return !model.lastError.isEmpty }

    private var detail: String {
        if failed { return model.lastError }
        let reason = model.status.closedReason
        return reason == "Disconnected" ? "" : reason
    }

    var body: some View {
        VStack(spacing: 14) {
            if model.connecting || model.waitingForOwner {
                ProgressView()
                Text(verbatim: "Connecting to " + model.profile.host)
                    .font(.headline)
            } else {
                Image(systemName: failed ? "exclamationmark.triangle.fill" : "bolt.horizontal.circle")
                    .font(.system(size: 34))
                    .foregroundColor(failed ? .orange : .secondary)
                Text(failed ? "Could not connect" : "Disconnected")
                    .font(.headline)
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: 12) {
                    Button(failed ? "Try again" : "Reconnect") {
                        sessions.start(model, store: store)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Close") {
                        sessions.close(model)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(Color(white: 0.1).opacity(0.96))
        .cornerRadius(16)
        .padding()
    }
}

struct StatusBar: View {
    @ObservedObject var model: TerminalModel

    private var left: String {
        let st = model.status
        if !st.connected { return st.closedReason.isEmpty ? "Not connected" : st.closedReason }
        switch st.inhibited {
        case "system": return "X SYSTEM"
        case "error": return st.message.isEmpty ? "X II" : "X II  " + st.message
        default: return st.message
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: left)
                .foregroundColor(model.status.inhibited == "error" || !model.status.connected ? .red : .white)
                .lineLimit(1)
            Spacer()
            if model.status.messageWaiting { Text("MW").foregroundColor(.yellow) }
            if model.status.insert { Text("INS").foregroundColor(.yellow) }
            Text(verbatim: "\(model.screen.rows)x\(model.screen.cols)").foregroundColor(.gray)
            Text(verbatim: model.status.device).foregroundColor(.gray)
            Text(verbatim: "\(model.screen.cursorRow + 1)/\(model.screen.cursorCol + 1)").foregroundColor(.gray)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color(white: 0.12))
    }
}

/// The keys a 5250 needs and a keyboard for letters does not have. Where two rows of twelve
/// fit and there is height for them (an iPad), a panel: F13 to F24, F1 to F12 and one row of
/// the other keys, every key in sight. Otherwise one row: the keyboard key and the Fn switch
/// stay put, the rest scrolls; Fn changes the row between the other keys and F1 to F24.
struct KeyBar: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @ObservedObject var model: TerminalModel
    @Binding var showKeyboard: Bool
    var onScan: () -> Void = {}
    var onFind: () -> Void = {}
    /// F1 to F24 are in the bar (the session decides: see SessionView.barFunctionKeys).
    var functionKeys = true
    /// One row even where the panel would fit (see SessionView.shortWindow).
    var oneRow = false
    @Environment(\.verticalSizeClass) private var heightClass
    /// The row shows F1 to F24 instead of the other keys.
    @State private var showF = false

    private let actions: [(String, String)] = [
        ("Enter", "enter"), ("Tab", "tab"), ("BkTab", "backtab"), ("FldExit", "fieldExit"),
        ("Reset", "reset"), ("PgUp", "pageUp"), ("PgDn", "pageDown"), ("Attn", "attn"),
        ("SysRq", "sysreq"), ("Help", "help"),
    ]

    private static let panelKeyHeight: CGFloat = 34
    private static let panelGap: CGFloat = 5
    /// Twelve keys side by side need this much.
    private static let panelWidth: CGFloat = 620

    /// Little height: an iPhone on its side.
    private var low: Bool {
        return heightClass == .compact
    }

    var body: some View {
        Group {
            if low || oneRow {
                rowBody
            } else {
                ViewThatFits(in: .horizontal) {
                    // The width the panel asks for is fixed, so the choice does not depend
                    // on the words of its keys: it is taken wherever twelve keys fit.
                    panelBody.frame(minWidth: KeyBar.panelWidth, idealWidth: KeyBar.panelWidth, maxWidth: .infinity)
                    rowBody
                }
            }
        }
        // The keys stay inside the safe area; only the colour of the bar reaches the edges.
        .background(AppColors.bar.ignoresSafeArea(.container, edges: .horizontal))
    }

    private var panelBody: some View {
        VStack(spacing: KeyBar.panelGap) {
            if functionKeys {
                HStack(spacing: 5) {
                    ForEach(13...24, id: \.self) { n in
                        panelKey("F\(n)") { model.pressPF(n) }
                    }
                }
                HStack(spacing: 5) {
                    ForEach(1...12, id: \.self) { n in
                        panelKey("F\(n)") { model.pressPF(n) }
                    }
                }
            }
            HStack(spacing: 5) {
                panelKey(showKeyboard ? "Hide kbd" : "Keyboard") { showKeyboard.toggle() }
                if model.onSignonScreen && model.hasSavedPassword {
                    panelKey("Sign on", highlighted: true) { sessions.signOn(model, store: store) }
                }
                ForEach(actions, id: \.1) { item in
                    // Enter is on every keyboard; the panel has it while none is up.
                    if item.1 == "help" {
                        panelKey("Find", action: onFind)
                        panelKey("Scan", action: onScan)
                    }
                    if item.1 != "enter" || !showKeyboard {
                        panelKey(item.0) { model.press(item.1) }
                    }
                }
                panelKey("Disconnect") { model.disconnect() }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    private func panelKey(_ title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 2)
                .frame(maxWidth: .infinity)
                .frame(height: KeyBar.panelKeyHeight)
                .background(highlighted ? AppColors.accent : Color(white: 0.22))
                .foregroundColor(highlighted ? .black : .white)
                .cornerRadius(6)
        }
        .accessibilityIdentifier("bar-" + title)
    }

    private var rowBody: some View {
        HStack(spacing: 6) {
            key(showKeyboard ? "Hide kbd" : "Keyboard") { showKeyboard.toggle() }
            if functionKeys {
                key("Fn", highlighted: showF) { showF.toggle() }
                    .accessibilityLabel(showF ? "Other keys" : "Function keys")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if showF && functionKeys {
                        ForEach(1...24, id: \.self) { n in
                            key("F\(n)") { model.pressPF(n) }
                        }
                    } else {
                        if model.onSignonScreen && model.hasSavedPassword {
                            key("Sign on", highlighted: true) { sessions.signOn(model, store: store) }
                        }
                        ForEach(actions, id: \.1) { item in
                            if item.1 == "help" {
                                // Find and the scanner sit to the right, before Help.
                                key("Find", action: onFind)
                                key("Scan", action: onScan)
                            }
                            key(item.0) { model.press(item.1) }
                        }
                        key("Disconnect") { model.disconnect() }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, low ? 4 : 6)
    }

    private func key(_ title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: low ? 13 : 14, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, low ? 9 : 10)
                .frame(minWidth: low ? 40 : 44)
                .frame(height: low ? 26 : 32)
                .background(highlighted ? AppColors.accent : Color(white: 0.22))
                .foregroundColor(highlighted ? .black : .white)
                .cornerRadius(6)
        }
        .accessibilityIdentifier("bar-" + title)
    }
}

/// With a keyboard attached: F13 to F24 above F1 to F12 in two small rows at the foot of the
/// session, and nothing else. The arrow on the left folds the strip down to a thin line.
struct FunctionStrip: View {
    @ObservedObject var model: TerminalModel
    @Binding var minimised: Bool

    private static let keyHeight: CGFloat = 28
    private static let side: CGFloat = 30

    var body: some View {
        VStack(spacing: 3) {
            if minimised {
                HStack(spacing: 6) {
                    fold
                    Text(verbatim: "F1-F24")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Color(white: 0.6))
                    Spacer()
                }
            } else {
                HStack(spacing: 3) {
                    fold
                    ForEach(13...24, id: \.self) { n in
                        key(n)
                    }
                }
                HStack(spacing: 3) {
                    Color.clear.frame(width: FunctionStrip.side, height: FunctionStrip.keyHeight)
                    ForEach(1...12, id: \.self) { n in
                        key(n)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        // The keys stay inside the safe area; only the colour of the strip reaches the edges.
        .background(AppColors.bar.ignoresSafeArea(.container, edges: .horizontal))
    }

    private var fold: some View {
        Button {
            minimised.toggle()
        } label: {
            Image(systemName: minimised ? "chevron.up" : "chevron.down")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(AppColors.accent)
                .frame(width: FunctionStrip.side, height: minimised ? 22 : FunctionStrip.keyHeight)
                .background(Color(white: 0.16))
                .cornerRadius(5)
        }
        .accessibilityLabel(minimised ? "Show the function keys" : "Hide the function keys")
        .accessibilityIdentifier("strip-fold")
    }

    private func key(_ n: Int) -> some View {
        Button {
            model.pressPF(n)
        } label: {
            Text(verbatim: "F\(n)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
                .frame(height: FunctionStrip.keyHeight)
                .background(Color(white: 0.22))
                .foregroundColor(.white)
                .cornerRadius(5)
        }
        .accessibilityIdentifier("strip-F\(n)")
    }
}

/// Test runs in CI only (TN5250_UITEST_HOOKS): three dots in the corner of the screen that
/// change the keyboard while a session is open, as the settings do.
struct TestSwitches: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack {
            HStack(spacing: 6) {
                Spacer()
                ForEach(KeyboardLayout.allCases) { kind in
                    Button {
                        store.keyboardLayout = kind
                    } label: {
                        Color.white.opacity(0.06).frame(width: 16, height: 16)
                    }
                    .accessibilityIdentifier("uitest-kbd-" + kind.rawValue)
                }
            }
            Spacer()
        }
    }
}
