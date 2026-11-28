import Foundation
import Mobile
import UIKit

/// One screen as the Go core hands it over: 8 bytes per cell (see core/mobile).
struct ScreenState {
    var rows = 24
    var cols = 80
    var cells = Data()
    var cursorRow = 0
    var cursorCol = 0
    /// The labels that act on a tap, 6 bytes each (see core/mobile Hotspots).
    var hotspots = Data()

    static let cellBytes = 8
    static let hotspotBytes = 6
}

/// The status line under the screen.
struct StatusState {
    var connected = false
    var inhibited = "none"
    var message = ""
    var insert = false
    var messageWaiting = false
    var device = ""
    var closedReason = ""
}

/// One open session: owns the Go terminal and republishes its state on the main thread.
final class TerminalModel: NSObject, ObservableObject, Identifiable, MobileListenerProtocol {
    let id = UUID()

    @Published var profile: ConnectionProfile
    @Published var screen = ScreenState()
    @Published var status = StatusState()
    @Published var connecting = false
    /// Waiting for Face ID, Touch ID or the passcode before the saved password is used.
    @Published var waitingForOwner = false
    @Published var lastError = ""
    /// The screen is a sign-on screen (drives the "Sign on" key).
    @Published var onSignonScreen = false

    /// Which session of its connection this is (0 for the first): picks the letter or digit
    /// of a workstation name template.
    var deviceOrdinal = 0
    private var deviceRetries = 0
    private var connectedAt = Date.distantPast
    private var sawScreen = false

    /// Zoom and position of the screen view; not published, the view owns them while it lives.
    var viewZoom: CGFloat = 1
    var viewPan = CGPoint.zero

    private var terminal: MobileTerminal?
    private let lock = NSLock()
    private var refreshQueued = false
    /// User and password to type into the first sign-on screen after connecting.
    private var pendingUser = ""
    private var pendingPassword = ""
    private var signOnPending = false

    /// The session letter (A, B, ...): tells the open sessions apart.
    let letter: String
    /// A name the user gave this session; empty = the connection's name.
    @Published var customTitle = ""
    /// The connection has a password in the keychain (drives the "Sign on" key).
    @Published var hasSavedPassword = false

    init(profile: ConnectionProfile, letter: String = "A") {
        self.profile = profile
        self.letter = letter
        super.init()
        terminal = MobileNewTerminal(self)
        hasSavedPassword = Keychain.has(for: profile.id)
    }

    var title: String { return customTitle.isEmpty ? profile.title : customTitle }

    /// Types clipboard text at the cursor. Line ends become blanks: a 5250 field is one line.
    func paste(_ text: String) {
        var line = text.replacingOccurrences(of: "\r\n", with: " ")
        line = line.replacingOccurrences(of: "\n", with: " ")
        line = line.replacingOccurrences(of: "\r", with: " ")
        terminal?.typeText(line)
    }

    /// Arms the sign-on fill for the next connection.
    func prepareSignOn(user: String, password: String) {
        pendingUser = user
        pendingPassword = password
        signOnPending = !password.isEmpty
    }

    func connect() {
        guard !connecting else { return }
        connecting = true
        lastError = ""
        status.closedReason = ""
        let p = profile
        let term = terminal
        // The workstation name of this session: the template with its letter or digit.
        let device = DeviceName.expand(p.deviceName, user: p.user, ordinal: deviceOrdinal)
        sawScreen = false
        DispatchQueue.global(qos: .userInitiated).async {
            var failure = ""
            do {
                try term?.connect(p.host, port: p.port, useTLS: p.tls,
                                  trustAnyCertificate: p.trustAnyCertificate,
                                  wide: p.wide, codePage: p.codePage, deviceName: device)
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.connecting = false
                if failure.isEmpty {
                    self.connectedAt = Date()
                    self.refresh()
                } else {
                    self.lastError = failure
                    self.clearSignOn()
                }
            }
        }
    }

    /// Shows a built-in screen instead of connecting (pictures in a simulator run):
    /// "menu" or "source".
    func showDemo(_ kind: String) {
        do {
            try terminal?.demo(kind)
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }

    func disconnect() {
        clearSignOn()
        terminal?.close()
    }

    private func clearSignOn() {
        pendingUser = ""
        pendingPassword = ""
        signOnPending = false
    }

    func press(_ action: String) { terminal?.press(action) }
    func pressPF(_ n: Int) { terminal?.pressPF(n) }
    func type(_ text: String) { terminal?.typeText(text) }
    func setCursor(row: Int, col: Int) { terminal?.setCursor(row, col: col) }

    /// A tap on the screen: acts on a hotspot there (true), or is an ordinary tap (false).
    func tapHotspot(row: Int, col: Int) -> Bool {
        guard profile.style.hotspots, let term = terminal else { return false }
        if !term.tapHotspot(row, col: col) { return false }
        Haptics.tap()
        return true
    }

    /// Types user and password into the sign-on screen now. False on any other screen.
    @discardableResult
    func fillSignOn(user: String, password: String, enter: Bool) -> Bool {
        guard let term = terminal else { return false }
        return term.fillSignon(user, password: password, enter: enter)
    }

    // MARK: MobileListenerProtocol (called on Go threads)

    func screenChanged() {
        lock.lock()
        let queued = refreshQueued
        refreshQueued = true
        lock.unlock()
        if queued { return }
        DispatchQueue.main.async {
            self.lock.lock()
            self.refreshQueued = false
            self.lock.unlock()
            self.refresh()
        }
    }

    func alarm() {
        DispatchQueue.main.async {
            Haptics.alarm()
        }
    }

    func closed(_ reason: String?) {
        DispatchQueue.main.async {
            // Dropped right after connecting, before any screen: the workstation name is most
            // likely in use. A template with * or = gives the next name; try that one.
            if !self.sawScreen && DeviceName.varies(self.profile.deviceName) && self.deviceRetries < 10
                && Date().timeIntervalSince(self.connectedAt) < 8 {
                self.deviceRetries += 1
                self.deviceOrdinal += 1
                self.connect()
                return
            }
            self.status.closedReason = (reason ?? "").isEmpty ? "Disconnected" : (reason ?? "")
            self.clearSignOn()
            self.refresh()
        }
    }

    private func refresh() {
        guard let term = terminal else { return }
        term.setSourceColors(profile.style.sourceColors)
        var next = ScreenState()
        next.rows = term.rows()
        next.cols = term.cols()
        next.cells = term.cells() ?? Data()
        next.cursorRow = term.cursorRow()
        next.cursorCol = term.cursorCol()
        if profile.style.hotspots {
            next.hotspots = term.hotspots() ?? Data()
        }
        screen = next

        var st = status
        st.connected = term.connected()
        st.inhibited = term.inhibited()
        st.message = term.message()
        st.insert = term.insertMode()
        st.messageWaiting = term.messageWaiting()
        st.device = term.deviceName()
        // What a 5250 says with a sound, the app says with a vibration.
        if st.connected && !status.connected {
            Haptics.connected()
        }
        if st.inhibited == "error" && status.inhibited != "error" {
            Haptics.error()
        }
        status = st
        if st.connected && st.inhibited == "none" && !sawScreen {
            let shown: String = term.text()
            if !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sawScreen = true }
        }

        let signon = st.connected && term.signonScreen()
        if signon != onSignonScreen { onSignonScreen = signon }

        // The first unlocked screen after connecting decides, once: a sign-on screen gets the
        // saved user and password, anything else drops them.
        if signOnPending && st.connected && st.inhibited == "none" {
            if signon {
                let user = pendingUser
                let password = pendingPassword
                let enter = true // a saved password signs on: fill, then Enter
                clearSignOn()
                _ = term.fillSignon(user, password: password, enter: enter)
            } else {
                let text: String = term.text()
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    clearSignOn()
                }
            }
        }
    }
}

/// The open sessions and which one is in front.
final class SessionManager: ObservableObject {
    @Published var sessions: [TerminalModel] = []
    @Published var activeID: UUID?
    /// The home screen is in front although sessions are open.
    @Published var showingHome = true

    var active: TerminalModel? {
        return sessions.first { $0.id == activeID } ?? sessions.first
    }

    /// The host-server tool that is open (Run SQL Scripts, Files), full screen.
    @Published var tool: ToolTarget?
    /// A tool that waits for a user and a password to be typed.
    @Published var toolRequest: ToolRequest?

    /// Opens a tool for a connection. With a saved password it signs on with it, after the
    /// owner confirmed; without one it asks for the sign-on.
    func openTool(_ kind: ToolKind, profile: ConnectionProfile, store: AppStore) {
        if profile.user.isEmpty || !Keychain.has(for: profile.id) {
            toolRequest = ToolRequest(kind: kind, profile: profile)
            return
        }
        let open: (Bool) -> Void = { ok in
            if ok, let password = Keychain.get(for: profile.id) {
                self.tool = ToolTarget(kind: kind, profile: profile, user: profile.user, password: password)
            }
        }
        if store.confirmBeforePassword {
            DeviceAuth.confirm(reason: "Sign on to \(profile.title) for \(kind.title)", done: open)
        } else {
            open(true)
        }
    }

    /// Codes of the quick scan on the home screen, in scan order, until they are cleared.
    @Published var scanBatch: [String] = []

    /// The first letter no open session has.
    private func nextLetter() -> String {
        let used = Set(sessions.map { $0.letter })
        for character in "ABCDEFGHIJKLMNOPQRSTUVWXYZ" {
            let letter = String(character)
            if !used.contains(letter) { return letter }
        }
        return "Z"
    }

    /// Opens a new session for a connection and connects it.
    func open(_ profile: ConnectionProfile, store: AppStore) {
        let model = TerminalModel(profile: profile, letter: nextLetter())
        model.deviceOrdinal = sessions.filter { $0.profile.id == profile.id }.count
        sessions.append(model)
        activeID = model.id
        showingHome = false
        store.markUsed(profile.id)
        start(model, store: store)
    }

    /// Opens a session on the built-in demo screen.
    func openDemo(_ profile: ConnectionProfile, kind: String) {
        let model = TerminalModel(profile: profile, letter: nextLetter())
        sessions.append(model)
        activeID = model.id
        showingHome = false
        model.showDemo(kind)
    }

    /// Connects (or reconnects) a session; a saved password is fetched first, after the
    /// owner confirmed with Face ID, Touch ID or the passcode.
    func start(_ model: TerminalModel, store: AppStore) {
        let p = model.profile
        guard p.savePassword, Keychain.has(for: p.id) else {
            model.connect()
            return
        }
        let proceed: (Bool) -> Void = { ok in
            model.waitingForOwner = false
            if ok, let password = Keychain.get(for: p.id) {
                model.prepareSignOn(user: p.user, password: password)
            }
            model.connect()
        }
        if store.confirmBeforePassword {
            model.waitingForOwner = true
            DeviceAuth.confirm(reason: "Use the saved password for \(p.title)", done: proceed)
        } else {
            proceed(true)
        }
    }

    /// The "Sign on" key: types the saved user and password into the sign-on screen.
    func signOn(_ model: TerminalModel, store: AppStore) {
        let p = model.profile
        let fill: (Bool) -> Void = { ok in
            if ok, let password = Keychain.get(for: p.id) {
                model.fillSignOn(user: p.user, password: password, enter: true)
            }
        }
        if store.confirmBeforePassword {
            DeviceAuth.confirm(reason: "Use the saved password for \(p.title)", done: fill)
        } else {
            fill(true)
        }
    }

    func select(_ model: TerminalModel) {
        activeID = model.id
        showingHome = false
    }

    func close(_ model: TerminalModel) {
        model.disconnect()
        sessions.removeAll { $0.id == model.id }
        if activeID == model.id { activeID = sessions.last?.id }
        if sessions.isEmpty { showingHome = true }
    }

    /// A connection was edited: open sessions of it take the new look at once.
    func profileChanged(_ profile: ConnectionProfile) {
        for model in sessions where model.profile.id == profile.id {
            model.profile = profile
            model.hasSavedPassword = Keychain.has(for: profile.id)
        }
    }
}
