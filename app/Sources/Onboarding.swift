import SwiftUI

/// The first start: a greeting, then one question per page until the first connection and
/// the defaults exist.
struct OnboardingView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager

    enum Step: Int, CaseIterable {
        case welcome, connection, security, signOn, look, done
    }

    @State private var step = Step.welcome
    @State private var draft = ConnectionProfile()
    @State private var portText = "23"
    @State private var password = ""
    @State private var passwordTyped = false

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome {
                progress
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(AppColors.page.ignoresSafeArea())
        .onAppear(perform: applyTestStep)
    }

    // MARK: frame

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(1..<Step.allCases.count, id: \.self) { index in
                Capsule()
                    .fill(index <= step.rawValue ? AppColors.accent : Color(white: 0.25))
                    .frame(height: 4)
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 24)
        .padding(.top, 16)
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

    private func move(_ by: Int) {
        guard let next = Step(rawValue: step.rawValue + by) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { step = next }
    }

    // MARK: pages

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: welcomePage
        case .connection: connectionPage
        case .security: securityPage
        case .signOn: signOnPage
        case .look: lookPage
        case .done: donePage
        }
    }

    private var welcomePage: some View {
        VStack(spacing: 18) {
            Image(systemName: "terminal.fill")
                .font(.system(size: 64))
                .foregroundColor(AppColors.accent)
                .padding(.top, 40)
            Text("Welcome to TN5250")
                .font(.largeTitle.bold())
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
                           selected: !draft.trustAnyCertificate) { draft.trustAnyCertificate = false }
                ChoiceCard(icon: "exclamationmark.shield", title: "Its own (self-signed)",
                           detail: "Still encrypted, but the app cannot check that it talks to the right system.",
                           selected: draft.trustAnyCertificate) { draft.trustAnyCertificate = true }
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
        draft.tls = on
        if on && portText == "23" { portText = "992" }
        if !on && portText == "992" { portText = "23" }
        if !on { draft.trustAnyCertificate = false }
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

    /// TN5250_UITEST_STEP=n opens the walkthrough on page n with sample answers, so a
    /// simulator run in CI can take a picture of every page.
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
