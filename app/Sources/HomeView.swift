import SwiftUI

/// What the editor sheet is opened for.
struct EditorTarget: Identifiable {
    let id = UUID()
    var profile: ConnectionProfile
    var isNew: Bool
}

/// The home screen: open sessions, the saved connections, and the way to add one.
struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @State private var editor: EditorTarget?
    @State private var deleting: ConnectionProfile?
    @State private var showSettings = false
    @State private var showQuickScan = false
    /// The connection whose actions are folded out (narrow screens).
    @State private var expandedID: UUID?

    var body: some View {
        NavigationStack {
            List {
                if !sessions.sessions.isEmpty {
                    Section("Open sessions") {
                        ForEach(sessions.sessions) { model in
                            OpenSessionRow(model: model)
                        }
                    }
                }
                if store.connections.isEmpty {
                    Section {
                        emptyState
                    }
                } else {
                    Section("Connections") {
                        ForEach(store.sortedConnections) { profile in
                            ConnectionRow(
                                profile: profile,
                                expanded: expandedID == profile.id,
                                toggle: {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                        expandedID = expandedID == profile.id ? nil : profile.id
                                    }
                                },
                                connect: { sessions.open(profile, store: store) },
                                tool: { kind in sessions.openTool(kind, profile: profile, store: store) },
                                edit: { editor = EditorTarget(profile: profile, isNew: false) },
                                duplicate: { store.duplicate(profile) },
                                delete: { deleting = profile }
                            )
                        }
                    }
                }
            }
            .navigationTitle("TN5250")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showQuickScan = true
                    } label: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .accessibilityLabel("Quick scan")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        editor = EditorTarget(profile: store.blankProfile(), isNew: true)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New connection")
                }
            }
            .sheet(isPresented: $showQuickScan) {
                QuickScanSheet()
                    .environmentObject(store)
                    .environmentObject(sessions)
            }
            .sheet(item: $editor) { target in
                ConnectionEditor(profile: target.profile, isNew: target.isNew)
                    .environmentObject(store)
                    .environmentObject(sessions)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(store)
            }
            .confirmationDialog("Delete this connection?", isPresented: deletingShown, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let profile = deleting { store.remove(profile) }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text(verbatim: (deleting?.title ?? "") + " and its saved password are removed from this device.")
            }
        }
        .onAppear {
            // TN5250_UITEST_EXPAND folds out the first connection (pictures in CI).
            if ProcessInfo.processInfo.environment["TN5250_UITEST_EXPAND"] != nil && expandedID == nil {
                expandedID = store.sortedConnections.first?.id
            }
            // TN5250_UITEST_EDITOR opens the New connection sheet (pictures in CI).
            if ProcessInfo.processInfo.environment["TN5250_UITEST_EDITOR"] != nil && editor == nil {
                editor = EditorTarget(profile: store.blankProfile(), isNew: true)
            }
        }
    }

    private var deletingShown: Binding<Bool> {
        return Binding(get: { deleting != nil }, set: { shown in if !shown { deleting = nil } })
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 40))
                .foregroundColor(AppColors.accent)
            Text("No connections yet")
                .font(.headline)
            Text("Add the IBM i system you want to reach.")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button("Add a connection") {
                editor = EditorTarget(profile: store.blankProfile(), isNew: true)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }
}

/// One saved connection in the list. On a wide screen (iPad) a tap connects and Change,
/// Copy and Delete are buttons on the row. On a narrow screen (iPhone) the row shows only
/// the connection; a tap folds its actions out underneath: Connect, Change, Copy, Delete.
struct ConnectionRow: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let profile: ConnectionProfile
    let expanded: Bool
    let toggle: () -> Void
    let connect: () -> Void
    let tool: (ToolKind) -> Void
    let edit: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void

    private var narrow: Bool { return sizeClass == .compact }

    var body: some View {
        if narrow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    summary
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Color(white: 0.45))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(Text(verbatim: profile.title))
                if expanded {
                    HStack(spacing: 8) {
                        action("bolt.fill", "Connect", prominent: true, color: AppColors.accent, run: connect)
                        action("pencil", "Change", color: AppColors.accent, run: edit)
                        action("plus.square.on.square", "Copy", color: AppColors.accent, run: duplicate)
                        action("trash", "Delete", color: .red, run: delete)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    HStack(spacing: 8) {
                        action(ToolKind.sql.icon, "SQL scripts", color: .white) { tool(.sql) }
                        action(ToolKind.files.icon, "Files (IFS)", color: .white) { tool(.files) }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 10) {
                summary
                    .contentShape(Rectangle())
                    .onTapGesture(perform: connect)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(Text(verbatim: "Connect to " + profile.title))
                rowButton(ToolKind.sql.icon, label: ToolKind.sql.title, color: .white) { tool(.sql) }
                rowButton(ToolKind.files.icon, label: ToolKind.files.title, color: .white) { tool(.files) }
                rowButton("pencil", label: "Change", color: AppColors.accent, action: edit)
                rowButton("plus.square.on.square", label: "Copy", color: AppColors.accent, action: duplicate)
                rowButton("trash", label: "Delete", color: .red, action: delete)
            }
            .padding(.vertical, 4)
        }
    }

    /// The badge, the display name with its lock and key, and the host line.
    private var summary: some View {
        let palette = Palette.of(profile.style)
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(uiColor: palette.background))
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(white: 0.3), lineWidth: 1)
                Text(verbatim: String(profile.title.prefix(2)).uppercased())
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(uiColor: palette.color(0)))
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: profile.title)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if profile.tls {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .accessibilityLabel("Encrypted")
                    }
                    if profile.savePassword {
                        Image(systemName: "key.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .accessibilityLabel("Bypass sign-on")
                    }
                }
                Text(verbatim: profile.subtitle)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }

    /// One of the folded-out actions: an icon over its word.
    private func action(_ icon: String, _ title: String, prominent: Bool = false, color: Color,
                        run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                Text(verbatim: title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(prominent ? color : Color(white: 0.2))
            .foregroundColor(prominent ? .black : color)
            .cornerRadius(10)
        }
        .buttonStyle(.borderless)
    }

    private func rowButton(_ icon: String, label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .frame(width: 38, height: 38)
                .background(Color(white: 0.2))
                .foregroundColor(color)
                .cornerRadius(9)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

/// One open session in the list; a tap goes back to it.
struct OpenSessionRow: View {
    @EnvironmentObject var sessions: SessionManager
    @ObservedObject var model: TerminalModel

    private var state: String {
        if model.connecting || model.waitingForOwner { return "Connecting" }
        if model.status.connected { return model.status.device.isEmpty ? "Connected" : model.status.device }
        return "Disconnected"
    }

    private var dot: Color {
        if model.connecting || model.waitingForOwner { return .yellow }
        return model.status.connected ? .green : .red
    }

    var body: some View {
        Button {
            sessions.select(model)
        } label: {
            HStack(spacing: 10) {
                Circle().fill(dot).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.letter + "  " + model.title)
                        .foregroundColor(.primary)
                    Text(verbatim: model.profile.host)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(verbatim: state)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                sessions.close(model)
            } label: {
                Label("Close", systemImage: "xmark")
            }
            .tint(.red)
        }
    }
}

/// New connection and Edit connection.
struct ConnectionEditor: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    private let hadPassword: Bool
    @State private var profile: ConnectionProfile
    @State private var portText: String
    @State private var password = ""
    @State private var passwordTyped = false
    /// The password row shows dots and a Change button (a password is saved or was just set).
    @State private var masked: Bool
    @State private var removePassword = false
    @State private var changing = false
    @State private var newPassword = ""
    @State private var askDefaults: Bool
    @State private var defaultsApplied = false
    @State private var confirmDelete = false
    /// The device name block: own name or not, the typed part, a letter or a digit per session.
    @State private var useDevice: Bool
    @State private var deviceBase: String
    @State private var deviceLetter: Bool
    @State private var deviceDigit: Bool

    init(profile: ConnectionProfile, isNew: Bool) {
        self.isNew = isNew
        self.hadPassword = !isNew && Keychain.has(for: profile.id)
        let template = profile.deviceName.trimmingCharacters(in: .whitespaces)
        _useDevice = State(initialValue: !template.isEmpty)
        _deviceBase = State(initialValue: template.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "=", with: ""))
        _deviceLetter = State(initialValue: template.contains("*"))
        _deviceDigit = State(initialValue: template.contains("="))
        _profile = State(initialValue: profile)
        _portText = State(initialValue: String(profile.port))
        _askDefaults = State(initialValue: isNew)
        _masked = State(initialValue: !isNew && Keychain.has(for: profile.id))
    }

    /// The workstation name template the form describes ("" = the system assigns the name).
    private var deviceTemplate: String {
        let typed = deviceBase.trimmingCharacters(in: .whitespaces).uppercased()
        if !useDevice || typed.isEmpty { return "" }
        return typed + (deviceLetter ? "*" : "") + (deviceDigit ? "=" : "")
    }

    private var tlsBinding: Binding<Bool> {
        return Binding(get: { profile.tls }, set: { on in
            profile.tls = on
            if on && portText == "23" { portText = "992" }
            if !on && portText == "992" { portText = "23" }
            if !on { profile.trustAnyCertificate = false }
        })
    }

    private var hostIsEmpty: Bool {
        return profile.host.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if askDefaults {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Bring over your default style?", systemImage: "paintpalette")
                                .font(.headline)
                            Text("Theme, cursor, screen size and code page from your defaults.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                            HStack(spacing: 12) {
                                Button("Yes") {
                                    store.defaults.apply(to: &profile)
                                    defaultsApplied = true
                                    askDefaults = false
                                }
                                .buttonStyle(.borderedProminent)
                                Button("No") {
                                    askDefaults = false
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else if defaultsApplied {
                    Section {
                        Label("Default style applied", systemImage: "checkmark.circle.fill")
                            .foregroundColor(AppColors.accent)
                    }
                }

                Section("Connection") {
                    LabeledContent("Host") {
                        TextField("name or address", text: $profile.host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Display name") {
                        TextField("optional", text: $profile.name)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle("Encrypted (TLS)", isOn: tlsBinding)
                    if profile.tls {
                        Picker("Certificate", selection: $profile.trustAnyCertificate) {
                            Text("From a public authority").tag(false)
                            Text("Its own (self-signed)").tag(true)
                        }
                    }
                    HStack {
                        Text("Port")
                        Spacer()
                        TextField("port", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }

                Section {
                    LabeledContent("User") {
                        TextField("user profile", text: $profile.user)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    if masked {
                        HStack {
                            Text("Password")
                            Spacer()
                            Text(verbatim: "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}")
                                .foregroundColor(.secondary)
                            Button("Change") {
                                newPassword = ""
                                changing = true
                            }
                            .buttonStyle(.borderless)
                        }
                    } else {
                        LabeledContent("Password") {
                            SecureField("not saved", text: $password)
                                .multilineTextAlignment(.trailing)
                                .onChange(of: password) { value in
                                    // The first character switches bypass sign-on on; clearing it, off.
                                    let typed = !value.isEmpty
                                    if typed != passwordTyped {
                                        passwordTyped = typed
                                        profile.savePassword = typed
                                    }
                                }
                        }
                    }
                    Toggle("Bypass sign-on", isOn: $profile.savePassword)
                        .disabled(!masked && password.isEmpty)
                    if masked {
                        Button("Remove the saved password", role: .destructive) {
                            masked = false
                            removePassword = true
                            password = ""
                            passwordTyped = false
                            profile.savePassword = false
                        }
                    }
                } header: {
                    Text("Sign-on")
                } footer: {
                    Text("Bypass sign-on fills in the sign-on screen and presses Enter. The password stays in the keychain of this device, never in iCloud.")
                }

                Section {
                    Toggle("Wide screen (27 x 132)", isOn: $profile.wide)
                    Toggle("Enhanced interface", isOn: $profile.enhanced)
                    CodePagePicker(codePage: $profile.codePage)
                } header: {
                    Text("Screen")
                } footer: {
                    Text("Wide screen: programs that can use 132 columns, like SEU and PDM, show more of each line. Enhanced interface: windows, choices, push buttons and scroll bars of a program become controls to tap. Both apply from the next connection.")
                }

                Section {
                    Toggle("Own device name", isOn: $useDevice)
                    if useDevice {
                        LabeledContent("Name") {
                            TextField("for example MYDEVICE", text: $deviceBase)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.trailing)
                        }
                        Toggle("Add a letter per session (A, B, C)", isOn: $deviceLetter)
                        Toggle("Add a number per session (0 to 9)", isOn: $deviceDigit)
                        if !deviceTemplate.isEmpty {
                            LabeledContent("First session", value: DeviceName.expand(deviceTemplate, user: profile.user, ordinal: 0))
                        }
                    }
                } header: {
                    Text("Device name")
                } footer: {
                    Text("Off: the system names the session (QPADEV and a number). On: your own name, at most 10 letters and digits; &USERN in the name stands for the user. With a letter or a number, each session of this connection gets its own name, and a name that is in use moves on to the next one.")
                }

                Section("Look") {
                    StyleFields(style: $profile.style)
                    if !isNew {
                        Button("Copy the defaults into this connection") {
                            store.defaults.apply(to: &profile)
                        }
                    }
                }

                Section("Barcode scanner") {
                    ScanFields(style: $profile.style)
                }

                if !isNew {
                    Section {
                        Button("Delete connection", role: .destructive) {
                            confirmDelete = true
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New connection" : "Edit connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(hostIsEmpty)
                }
            }
            .confirmationDialog("Delete this connection?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.remove(profile)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Change password", isPresented: $changing) {
                SecureField("New password", text: $newPassword)
                Button("Save") {
                    if !newPassword.isEmpty {
                        password = newPassword
                        masked = true
                        removePassword = false
                    }
                    newPassword = ""
                }
                Button("Cancel", role: .cancel) {
                    newPassword = ""
                }
            } message: {
                Text("What do you want to change your password to?")
            }
        }
    }

    private func save() {
        var p = profile
        p.host = profile.host.trimmingCharacters(in: .whitespaces)
        p.name = profile.name.trimmingCharacters(in: .whitespaces)
        p.user = profile.user.trimmingCharacters(in: .whitespaces)
        p.deviceName = deviceTemplate
        if let port = Int(portText), port > 0, port < 65536 {
            p.port = port
        } else {
            p.port = p.tls ? 992 : 23
        }
        // The password is kept whether bypass sign-on is on or off; only Remove deletes it.
        if !password.isEmpty {
            Keychain.set(password, for: p.id)
        } else if removePassword {
            Keychain.delete(for: p.id)
        }
        let hasPassword = !password.isEmpty || (hadPassword && !removePassword)
        if !hasPassword {
            p.savePassword = false
        }
        p.autoSignOn = false
        password = ""
        store.upsert(p)
        sessions.profileChanged(p)
        dismiss()
    }
}

/// The defaults for new connections and the app-wide switches.
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return short + " (" + build + ")"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StyleFields(style: $store.defaults.style)
                    Toggle("Wide screen (27 x 132)", isOn: $store.defaults.wide)
                    Toggle("Enhanced interface", isOn: $store.defaults.enhanced)
                    CodePagePicker(codePage: $store.defaults.codePage)
                } header: {
                    Text("Defaults for new connections")
                } footer: {
                    Text("A new connection can take these over. Connections you already have keep their own settings.")
                }

                Section("Barcode scanner defaults") {
                    ScanFields(style: $store.defaults.style)
                }

                Section {
                    Toggle("Ask for \(DeviceAuth.name) first", isOn: $store.confirmBeforePassword)
                } header: {
                    Text("Saved passwords")
                } footer: {
                    Text("Before the app types a saved password into a sign-on screen.")
                }

                Section {
                    Toggle("Reconnect when the app comes back", isOn: $store.reconnectOnReturn)
                    Toggle("Keep the screen on in a session", isOn: $store.keepAwake)
                } header: {
                    Text("Sessions")
                } footer: {
                    Text("iOS pauses an app shortly after you leave it or the device locks, and the host may end a session that does not answer. The app keeps its connections alive for a short look at another app; a session that was lost anyway is connected again when you return. With bypass sign-on it signs on again; the job you were in has ended or waits as a disconnected job, as the system is set up. Keep the screen on: the device does not lock itself while a session is in front.")
                }

                Section {
                    Toggle("Haptic feedback", isOn: $store.haptics)
                } footer: {
                    Text("A vibration for keys, hotspots, scans, input errors, the host's alarm and a new connection. iPhone only: an iPad has no vibration motor.")
                }

                Section {
                    Toggle("TN5250 keyboard", isOn: $store.ownKeyboard)
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text("A compact English (US) keyboard with a number row and arrow keys, and nothing between a key and the screen: no autocorrect, no suggestions. Off: the keyboard of iOS, in your language.")
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                    Button("Show the welcome setup again") {
                        store.onboarded = false
                        dismiss()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
