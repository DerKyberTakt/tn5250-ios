import SwiftUI

/// The first start: a greeting, then one question per page until the first connection and
/// the defaults exist. A little 5250 screen on top shows every answer as it is given.
struct OnboardingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// The numbers are what TN5250_UITEST_STEP takes; they stay as they are. The pages come
    /// in the order of `order`: the keys page was added later and sits before the last one.
    enum Step: Int, CaseIterable {
        case welcome, connection, security, signOn, look, done, keys

        static let order: [Step] = [.welcome, .connection, .security, .signOn, .look, .keys, .done]
    }

    /// Where the cursor of the little screen stands.
    private enum MockField {
        case host, user, password, message
    }

    @State private var step = Step.welcome
    @State private var draft = ConnectionProfile()
    @State private var portText = "23"
    @State private var password = ""
    @State private var passwordTyped = false
    /// The pages move to the left on Continue and to the right on Back.
    @State private var forward = true
    /// The line the little screen types on the first and on the last page.
    @State private var typed = ""
    /// Counts the lines that were started: an older one stops typing.
    @State private var typeToken = 0
    /// What the last key of the keys page did.
    @State private var keyNote = ""
    /// The field the cursor is in on the keys page (Tab moves it).
    @State private var keyField = 0
    @State private var burst = false

    private static let sampleKeys: [String] = ["Enter", "F3", "F12", "Tab", "PgUp", "PgDn"]

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome {
                progress
            }
            if verticalSizeClass != .compact {
                mock
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .id(step)
            .transition(pageTransition)
            footer
        }
        .background(AppColors.page.ignoresSafeArea())
        .onAppear(perform: start)
        .onChange(of: draft.style.theme) { _ in Haptics.tick() }
        .onChange(of: draft.style.cursor) { _ in Haptics.tick() }
    }

    // MARK: frame

    private var position: Int {
        return Step.order.firstIndex(of: step) ?? 0
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(1..<Step.order.count, id: \.self) { index in
                StepPill(filled: index <= position)
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return AnyTransition.opacity }
        let enter: Edge = forward ? .trailing : .leading
        let leave: Edge = forward ? .leading : .trailing
        return AnyTransition.asymmetric(
            insertion: AnyTransition.move(edge: enter).combined(with: .opacity),
            removal: AnyTransition.move(edge: leave).combined(with: .opacity))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step == .welcome {
                Button("Skip setup") { store.onboarded = true }
                    .foregroundColor(.secondary)
            } else if step == .done {
                Button("Not now") { finish(connect: false) }
                    .foregroundColor(.secondary)
            } else {
                Button("Back") { move(-1) }
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(action: primaryAction) {
                Text(primaryTitle)
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(canContinue ? AppColors.accent : Color(white: 0.25))
                    .foregroundColor(canContinue ? .black : .gray)
                    .cornerRadius(12)
            }
            .disabled(!canContinue)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(AppColors.bar)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get started"
        case .done: return "Connect now"
        default: return "Continue"
        }
    }

    private var canContinue: Bool {
        if step == .connection {
            return !draft.host.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    private func primaryAction() {
        if step == .done {
            finish(connect: true)
        } else {
            move(1)
        }
    }

    /// Goes one page on or back: a tick to feel, and the page slides with a spring.
    private func move(_ by: Int) {
        let index = position + by
        guard index >= 0, index < Step.order.count else { return }
        let next = Step.order[index]
        Haptics.tick()
        // The direction first: the page that leaves has to know it before it moves.
        forward = by > 0
        DispatchQueue.main.async {
            let motion: Animation = reduceMotion ? Animation.easeInOut(duration: 0.2)
                : Animation.spring(response: 0.42, dampingFraction: 0.84)
            withAnimation(motion) {
                step = next
            }
            arrived()
        }
    }

    /// What a page does when it comes up.
    private func arrived() {
        switch step {
        case .welcome:
            typeLine("Welcome to TN5250")
        case .done:
            Haptics.success()
            typeLine(greeting)
            fireBurst()
        default:
            typeToken += 1
            typed = ""
        }
    }

    /// Types a line on the little screen; with Reduce Motion (and in a run for pictures)
    /// it stands there at once.
    private func typeLine(_ text: String) {
        typeToken += 1
        let token = typeToken
        if reduceMotion || Flair.testRun {
            typed = text
            return
        }
        typed = ""
        Flair.typeOut(text, every: 0.045, after: 0.3) { part in
            if token == typeToken {
                typed = part
            }
        }
    }

    private func fireBurst() {
        burst = false
        if reduceMotion || Flair.testRun {
            burst = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation(.easeOut(duration: 0.8)) {
                burst = true
            }
        }
    }

    private var greeting: String {
        let user = draft.user.trimmingCharacters(in: .whitespaces).uppercased()
        if user.isEmpty { return "Setup complete. Ready to connect." }
        return "Welcome " + String(user.prefix(10)) + ". Ready to connect."
    }

    // MARK: the little screen

    private var palette: Palette {
        return Palette.of(draft.style)
    }

    private func tint(_ index: Int) -> Color {
        return Color(uiColor: palette.color(index))
    }

    private var mock: some View {
        MockScreen(lines: mockLines, background: Color(uiColor: palette.background),
                   bold: draft.style.boldText, fontSize: sizeClass == .regular ? 14 : 12)
            .overlay(alignment: .topTrailing) {
                if step != .welcome {
                    LockBadge(closed: draft.tls)
                        .padding(9)
                }
            }
            .overlay {
                if step == .done && !reduceMotion {
                    Burst(fired: burst)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: draft.style.theme)
            .frame(maxWidth: 560)
            .padding(.horizontal, 24)
            .padding(.top, 14)
    }

    /// The field the cursor is in on this page.
    private var cursorField: MockField {
        switch step {
        case .welcome, .done: return .message
        case .connection: return .host
        case .signOn: return password.isEmpty ? .user : .password
        case .keys: return keyField == 0 ? .user : .password
        default: return .user
        }
    }

    /// The cursor in the style that is chosen, when it stands in this field.
    private func cursor(_ field: MockField) -> [MockSegment] {
        if field != cursorField { return [] }
        let glyph: String
        switch draft.style.cursor {
        case .block: glyph = Flair.block
        case .underline: glyph = "_"
        case .bar: glyph = "|"
        }
        return [MockSegment(text: glyph, color: Color(uiColor: palette.cursor))]
    }

    /// An input field of the little screen: what is typed, the cursor, and the rest of
    /// its underline.
    private func field(_ text: String, width: Int, at place: MockField) -> [MockSegment] {
        let shown = String(text.prefix(width))
        let mark: [MockSegment] = cursor(place)
        let rest = max(0, width - shown.count - mark.count)
        var out: [MockSegment] = [MockSegment(text: shown, color: tint(3))]
        out += mark
        out.append(MockSegment(text: String(repeating: "_", count: rest), color: tint(0)))
        return out
    }

    private var mockSecurity: String {
        return (draft.tls ? "TLS" : "Telnet") + "  port " + String(resolvedPort)
    }

    /// The line at the foot of the little screen: what this page has to say.
    private var mockMessage: String {
        switch step {
        case .welcome, .done:
            return typed
        case .connection:
            let name = draft.name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? "Type the host name below" : "Shown as: " + String(name.prefix(24))
        case .security:
            if !draft.tls { return "Not encrypted" }
            return draft.trustAnyCertificate ? "Encrypted, certificate not checked" : "Encrypted, certificate checked"
        case .signOn:
            if draft.savePassword { return "Bypass sign-on: on" }
            return password.isEmpty ? "You sign on yourself" : "Password saved, sign-on by you"
        case .look:
            return draft.style.theme.title + ", " + draft.style.cursor.title.lowercased() + " cursor, "
                + (draft.wide ? "27 x 132" : "24 x 80")
        case .keys:
            return keyNote.isEmpty ? "Tap a key below" : keyNote
        }
    }

    private var mockLines: [MockLine] {
        let green: Color = tint(0)
        let white: Color = tint(1)
        let yellow: Color = tint(4)
        let blue: Color = tint(6)
        let blank: [MockSegment] = [MockSegment(text: " ", color: green)]
        let host = draft.host.trimmingCharacters(in: .whitespaces)
        let stars = String(repeating: "*", count: min(password.count, 10))

        var lines: [MockLine] = []
        lines.append(MockLine(id: 0, segments: [MockSegment(text: "Sign On", color: white)], centered: true))
        lines.append(MockLine(id: 1, segments: [MockSegment(text: " System  . . :  ", color: green)]
            + field(host, width: 22, at: .host)))
        lines.append(MockLine(id: 2, segments: [MockSegment(text: " Security  . :  ", color: green),
                                                MockSegment(text: mockSecurity, color: white)]))
        lines.append(MockLine(id: 3, segments: blank))
        lines.append(MockLine(id: 4, segments: [MockSegment(text: " User  . . . :  ", color: green)]
            + field(draft.user.uppercased(), width: 10, at: .user)))
        lines.append(MockLine(id: 5, segments: [MockSegment(text: " Password  . :  ", color: green)]
            + field(stars, width: 10, at: .password)))
        lines.append(MockLine(id: 6, segments: blank))
        lines.append(MockLine(id: 7, segments: [MockSegment(text: " " + mockMessage, color: yellow)]
            + cursor(.message)))
        lines.append(MockLine(id: 8, segments: [MockSegment(text: " F3=Exit   F12=Cancel", color: blue)]))
        return lines
    }

    // MARK: pages

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: welcomePage
        case .connection: connectionPage
        case .security: securityPage
        case .signOn: signOnPage
        case .look: lookPage
        case .keys: keysPage
        case .done: donePage
        }
    }

    private var welcomePage: some View {
        VStack(spacing: 18) {
            Text("Welcome to TN5250")
                .font(.largeTitle.bold())
                .padding(.top, 8)
            Text("A 5250 terminal for IBM i, on your iPhone and iPad.")
                .font(.title3)
                .foregroundColor(.secondary)
            Text("Let's set up your first connection. It takes about a minute, and everything can be changed later.")
                .foregroundColor(.secondary)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 14) {
                Label("Your systems, one tap away", systemImage: "bolt.fill")
                Label("Passwords stay on this device", systemImage: "lock.fill")
                Label("Several sessions side by side", systemImage: "rectangle.on.rectangle")
            }
            .padding(.top, 14)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var connectionPage: some View {
        Group {
            StepHeader(icon: "server.rack", title: "Your first connection",
                       text: "Which system do you want to reach?")
            LabeledField("Host name or address") {
                TextField("ibmi.example.com", text: $draft.host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
            LabeledField("Display name") {
                TextField("For example Production", text: $draft.name)
                    .autocorrectionDisabled()
            }
            Text("The display name is what the tabs and lists show. Leave it empty and the app shows the host name.")
                .font(.footnote)
                .foregroundColor(.secondary)
            LabeledField("Host code page (language of the system)") {
                HStack {
                    CodePagePicker(codePage: $draft.codePage)
                        .labelsHidden()
                    Spacer()
                }
            }
        }
    }

    private var securityPage: some View {
        Group {
            StepHeader(icon: "lock.shield", title: "Is the connection encrypted?",
                       text: "Inside a company network it is often plain Telnet. Over the internet it should be TLS. Your administrator knows which one the system offers.")
            ChoiceCard(icon: "lock.fill", title: "Yes, use TLS", detail: "Encrypted, usually port 992",
                       selected: draft.tls) { setTLS(true) }
            ChoiceCard(icon: "lock.open", title: "No, plain Telnet", detail: "Not encrypted, usually port 23",
                       selected: !draft.tls) { setTLS(false) }
            if draft.tls {
                Text("Which certificate does the system have?")
                    .font(.headline)
                    .padding(.top, 6)
                ChoiceCard(icon: "checkmark.seal.fill", title: "From a public authority",
                           detail: "The app checks it. Recommended.",
                           selected: !draft.trustAnyCertificate) { setTrustAny(false) }
                ChoiceCard(icon: "exclamationmark.shield", title: "Its own (self-signed)",
                           detail: "Still encrypted, but the app cannot check that it talks to the right system.",
                           selected: draft.trustAnyCertificate) { setTrustAny(true) }
            }
            LabeledField("Port") {
                TextField("port", text: $portText)
                    .keyboardType(.numberPad)
            }
        }
    }

    private var signOnPage: some View {
        Group {
            StepHeader(icon: "person.crop.circle", title: "Signing on",
                       text: "Optional. With a user and a password the app can sign on for you.")
            LabeledField("User") {
                TextField("user profile", text: $draft.user)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            LabeledField("Password") {
                SecureField("password", text: $password)
                    .onChange(of: password) { value in
                        // The first character switches bypass sign-on on; clearing it, off.
                        let typed = !value.isEmpty
                        if typed != passwordTyped {
                            passwordTyped = typed
                            draft.savePassword = typed
                        }
                    }
            }
            Toggle("Bypass sign-on", isOn: $draft.savePassword)
                .disabled(password.isEmpty)
            Text("Bypass sign-on fills in the sign-on screen and presses Enter. The password stays in the keychain of this device, never in iCloud, and the app asks for \(DeviceAuth.name) before it uses it.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private var lookPage: some View {
        Group {
            StepHeader(icon: "paintpalette", title: "Make it yours",
                       text: "Pick how the screen looks. This becomes your default: new connections can start from it.")
            ThemePicker(theme: $draft.style.theme)
            Text("Cursor")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
            Picker("Cursor", selection: $draft.style.cursor) {
                ForEach(CursorStyle.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            Toggle("Bold text", isOn: $draft.style.boldText)
            Toggle("Wide screen (27 x 132)", isOn: $draft.wide)
            Text("Programs that can use 132 columns, like SEU and PDM, then show more of each line. Other screens stay 24 x 80.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private var keysPage: some View {
        Group {
            StepHeader(icon: "keyboard", title: "Feel the keys",
                       text: "A 5250 needs keys a phone does not have. In a session they sit in a bar under the screen. Tap a few: the screen above answers.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(OnboardingView.sampleKeys, id: \.self) { key in
                    Button {
                        pressKey(key)
                    } label: {
                        Text(verbatim: key)
                    }
                    .buttonStyle(KeyCapStyle())
                }
            }
            if verticalSizeClass == .compact && !keyNote.isEmpty {
                // No room for the little screen: the answer stands here.
                Text(verbatim: keyNote)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(AppColors.accent)
            }
            Text("The bar scrolls sideways: Enter, Tab, Field Exit, Page Up and Page Down, and F1 to F24. On an iPhone every key taps back; Settings can switch that off.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private var donePage: some View {
        Group {
            StepHeader(icon: "checkmark.circle.fill", title: "You're set",
                       text: "Your connection is saved and your look is the default for new ones.")
            VStack(alignment: .leading, spacing: 10) {
                summaryRow("Connection", value: summaryTitle)
                summaryRow("Host", value: summaryHost)
                summaryRow("Security", value: summarySecurity)
                summaryRow("Sign-on", value: summarySignOn)
                summaryRow("Look", value: draft.style.theme.title + ", " + (draft.wide ? "27 x 132" : "24 x 80"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColors.card)
            .cornerRadius(12)
            Text("Add more connections with + on the home screen. Settings holds your defaults.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private func summaryRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .foregroundColor(.secondary)
                .frame(width: 100, alignment: .leading)
            Text(verbatim: value)
        }
        .font(.subheadline)
    }

    private var summaryTitle: String {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? draft.host.trimmingCharacters(in: .whitespaces) : name
    }

    private var summaryHost: String {
        return draft.host.trimmingCharacters(in: .whitespaces) + ":" + String(resolvedPort)
    }

    private var summarySecurity: String {
        if !draft.tls { return "Plain Telnet" }
        return draft.trustAnyCertificate ? "TLS, self-signed certificate" : "TLS, certificate checked"
    }

    private var summarySignOn: String {
        let user = draft.user.trimmingCharacters(in: .whitespaces)
        if !password.isEmpty {
            return (user.isEmpty ? "Password" : user + ", password") + " saved"
                + (draft.savePassword ? ", bypass sign-on" : "")
        }
        return user.isEmpty ? "Typed by you" : user + ", password typed by you"
    }

    // MARK: actions

    private var resolvedPort: Int {
        if let port = Int(portText), port > 0, port < 65536 { return port }
        return draft.tls ? 992 : 23
    }

    private func setTLS(_ on: Bool) {
        if on != draft.tls {
            // The padlock of the little screen snaps shut, or opens.
            if on {
                Haptics.snap()
            } else {
                Haptics.tick()
            }
        }
        draft.tls = on
        if on && portText == "23" { portText = "992" }
        if !on && portText == "992" { portText = "23" }
        if !on { draft.trustAnyCertificate = false }
    }

    private func setTrustAny(_ on: Bool) {
        if on != draft.trustAnyCertificate {
            Haptics.tick()
        }
        draft.trustAnyCertificate = on
    }

    /// A key of the keys page: it taps back as in a session, and the little screen says
    /// what the key is for. Nothing is saved.
    private func pressKey(_ key: String) {
        Haptics.key()
        switch key {
        case "Enter":
            keyNote = "Enter: the screen goes to the system"
        case "F3":
            keyNote = "F3: exit"
        case "F12":
            keyNote = "F12: one screen back"
        case "Tab":
            keyField = keyField == 0 ? 1 : 0
            keyNote = "Tab: the next field"
        case "PgUp":
            keyNote = "Page Up: the list rolls back"
        default:
            keyNote = "Page Down: more of the list"
        }
    }

    /// Saves the first connection, makes its look the defaults and leaves the walkthrough.
    private func finish(connect: Bool) {
        var profile = draft
        profile.host = draft.host.trimmingCharacters(in: .whitespaces)
        profile.name = draft.name.trimmingCharacters(in: .whitespaces)
        profile.user = draft.user.trimmingCharacters(in: .whitespaces)
        profile.port = resolvedPort
        if !password.isEmpty {
            Keychain.set(password, for: profile.id)
        } else {
            profile.savePassword = false
        }
        profile.autoSignOn = false
        password = ""

        var defaults = ProfileDefaults()
        defaults.style = profile.style
        defaults.wide = profile.wide
        defaults.codePage = profile.codePage
        store.defaults = defaults
        store.upsert(profile)
        store.onboarded = true
        if connect {
            sessions.open(profile, store: store)
        }
    }

    /// The first page comes up: a test run may ask for another one.
    private func start() {
        applyTestStep()
        arrived()
    }

    /// TN5250_UITEST_STEP=n opens the walkthrough on page n with sample answers, so a
    /// simulator run in CI can take a picture of every page (0 to 5 as before; 6 is the
    /// keys page).
    private func applyTestStep() {
        guard let text = ProcessInfo.processInfo.environment["TN5250_UITEST_STEP"],
              let number = Int(text), let target = Step(rawValue: number) else { return }
        if target != .welcome {
            draft.name = "Production"
            draft.host = "ibmi.example.com"
            draft.tls = true
            draft.user = "DEMO"
            draft.savePassword = true
            draft.style.theme = .midnight
            portText = "992"
            password = "sample"
        }
        step = target
    }
}
