import Foundation
import LocalAuthentication
import Security
import UIKit

// MARK: style

/// The colour set of the 5250 screen.
enum ScreenTheme: String, Codable, CaseIterable, Identifiable {
    case classic, midnight, amber, paper, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .midnight: return "Midnight"
        case .amber: return "Amber"
        case .paper: return "Paper"
        case .custom: return "Custom"
        }
    }

    var detail: String {
        switch self {
        case .classic: return "Green on black"
        case .midnight: return "Soft colours on dark blue"
        case .amber: return "Amber on black"
        case .paper: return "Dark text on a light page"
        case .custom: return "Your own colours"
        }
    }
}

enum CursorStyle: String, Codable, CaseIterable, Identifiable {
    case block, underline, bar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .block: return "Block"
        case .underline: return "Underline"
        case .bar: return "Bar"
        }
    }
}

/// The keyboards to choose from (Settings > Keyboard).
enum KeyboardLayout: String, Codable, CaseIterable, Identifiable {
    /// The keyboard of iOS, in the language of the device.
    case system
    /// The app's own: letters, a number row and the arrow keys.
    case classic
    /// The app's own with an Fn key that slides the letters aside for F1 to F24.
    case function

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .system: return "Keyboard of iOS"
        case .classic: return "TN5250"
        case .function: return "TN5250 with function keys"
        }
    }

    var detail: String {
        switch self {
        case .system: return "The keyboard you know, in your language. The function keys are in the key bar."
        case .classic: return "English (US) with a number row and arrow keys. No autocorrect, no suggestions."
        case .function: return "The same, with an Fn key: it slides the letters aside for F1 to F24, and ABC brings them back."
        }
    }
}

/// How a session looks and feels. The defaults hold one of these; every connection has its own.
struct StyleSettings: Codable, Equatable {
    var theme = ScreenTheme.classic
    var cursor = CursorStyle.block
    var boldText = false
    /// The characters are widened so the screen reaches from edge to edge, where it would
    /// otherwise stand in the middle with empty space beside it. On by default on an iPhone.
    var fillWidth = UIDevice.current.userInterfaceIdiom == .phone
    var showFunctionKeys = true
    var haptics = true
    /// A tap on a menu option or a function key label acts on it.
    var hotspots = true
    /// Source code in SEU gets colours (keywords, comments, strings, ...).
    var sourceColors = true
    /// The camera scanner: what follows the typed code, one scan or many, UPC-A length.
    var scanAfter = ScanAfter.enter
    var scanContinuous = true
    var scanUPC12 = true
    /// The colours of the Custom theme as "#RRGGBB": the background, then green, white, red,
    /// turquoise, yellow, pink and blue.
    var customColors = StyleSettings.classicHex

    static let classicHex = ["#000000", "#24D930", "#FFFFFF", "#FF4040", "#40E0E0", "#FFFF40", "#FF61FF", "#6180FF"]

    init() {}

    enum CodingKeys: String, CodingKey {
        case theme, cursor, boldText, fillWidth, showFunctionKeys, haptics, hotspots, sourceColors
        case scanAfter, scanContinuous, scanUPC12, customColors
    }

    // Every key is optional when reading, so a newer build can add settings without
    // losing what an older build saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(ScreenTheme.self, forKey: .theme) ?? .classic
        cursor = try c.decodeIfPresent(CursorStyle.self, forKey: .cursor) ?? .block
        boldText = try c.decodeIfPresent(Bool.self, forKey: .boldText) ?? false
        fillWidth = try c.decodeIfPresent(Bool.self, forKey: .fillWidth) ?? (UIDevice.current.userInterfaceIdiom == .phone)
        showFunctionKeys = try c.decodeIfPresent(Bool.self, forKey: .showFunctionKeys) ?? true
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? true
        hotspots = try c.decodeIfPresent(Bool.self, forKey: .hotspots) ?? true
        sourceColors = try c.decodeIfPresent(Bool.self, forKey: .sourceColors) ?? true
        scanAfter = try c.decodeIfPresent(ScanAfter.self, forKey: .scanAfter) ?? .enter
        scanContinuous = try c.decodeIfPresent(Bool.self, forKey: .scanContinuous) ?? true
        let colors = try c.decodeIfPresent([String].self, forKey: .customColors) ?? StyleSettings.classicHex
        customColors = colors.count == 8 ? colors : StyleSettings.classicHex
        scanUPC12 = try c.decodeIfPresent(Bool.self, forKey: .scanUPC12) ?? true
    }
}

/// The colours of a theme: the screen background and the seven 5250 colours in the order of
/// the Go core (green, white, red, turquoise, yellow, pink, blue).
struct Palette {
    var background: UIColor
    var colors: [UIColor]
    var cursor: UIColor

    func color(_ index: Int) -> UIColor {
        return index >= 0 && index < colors.count ? colors[index] : colors[0]
    }

    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> UIColor {
        return UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    /// The colours of a style: a built-in theme, or the style's own eight colours.
    static func of(_ style: StyleSettings) -> Palette {
        if style.theme != .custom { return of(style.theme) }
        return custom(style.customColors)
    }

    /// A palette from "#RRGGBB" texts: the background, then the seven 5250 colours.
    static func custom(_ hex: [String]) -> Palette {
        let base = of(ScreenTheme.classic)
        func pick(_ index: Int, _ fallback: UIColor) -> UIColor {
            return index < hex.count ? HexColor.color(hex[index], fallback: fallback) : fallback
        }
        let background = pick(0, base.background)
        var colors: [UIColor] = []
        for index in 0..<7 {
            colors.append(pick(index + 1, base.colors[index]))
        }
        var white: CGFloat = 0
        var alpha: CGFloat = 0
        background.getWhite(&white, alpha: &alpha)
        // A dark cursor on a light page, a light one on a dark screen.
        let cursor = white > 0.6 ? UIColor(white: 0, alpha: 0.35) : UIColor(white: 1, alpha: 0.45)
        return Palette(background: background, colors: colors, cursor: cursor)
    }

    static func of(_ theme: ScreenTheme) -> Palette {
        switch theme {
        case .custom:
            return of(ScreenTheme.classic) // without a style there are no custom colours
        case .classic:
            return Palette(background: .black,
                           colors: [rgb(36, 217, 48), rgb(255, 255, 255), rgb(255, 64, 64), rgb(64, 224, 224),
                                    rgb(255, 255, 64), rgb(255, 97, 255), rgb(97, 128, 255)],
                           cursor: UIColor(white: 1, alpha: 0.45))
        case .midnight:
            return Palette(background: rgb(11, 18, 32),
                           colors: [rgb(126, 231, 135), rgb(230, 237, 243), rgb(255, 123, 114), rgb(118, 227, 234),
                                    rgb(242, 204, 96), rgb(210, 168, 255), rgb(121, 192, 255)],
                           cursor: UIColor(white: 1, alpha: 0.4))
        case .amber:
            return Palette(background: .black,
                           colors: [rgb(255, 176, 0), rgb(255, 224, 150), rgb(255, 96, 64), rgb(255, 200, 80),
                                    rgb(255, 240, 120), rgb(255, 150, 110), rgb(220, 150, 40)],
                           cursor: UIColor(red: 1, green: 0.8, blue: 0.3, alpha: 0.5))
        case .paper:
            return Palette(background: rgb(247, 245, 238),
                           colors: [rgb(11, 107, 43), rgb(20, 20, 20), rgb(192, 24, 24), rgb(0, 112, 122),
                                    rgb(138, 109, 0), rgb(160, 32, 160), rgb(31, 63, 191)],
                           cursor: UIColor(white: 0, alpha: 0.35))
        }
    }
}

// MARK: connections

/// One saved connection. The password is never in here: it lives in the keychain.
struct ConnectionProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var host = ""
    var port = 23
    var tls = false
    var trustAnyCertificate = false
    var user = ""
    var savePassword = false
    var autoSignOn = false // kept for stores of 0.2 and 0.3; a saved password always signs on now
    var wide = true
    /// The enhanced 5250 interface: the host sends windows, choices, push buttons and
    /// scroll bars as such, and the app draws them as controls to tap.
    var enhanced = false
    var codePage = 37
    var deviceName = ""
    var style = StyleSettings()
    var lastUsed: Date?

    init() {}

    enum CodingKeys: String, CodingKey {
        case id, name, host, port, tls, trustAnyCertificate, user, savePassword, autoSignOn
        case wide, enhanced, codePage, deviceName, style, lastUsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 23
        tls = try c.decodeIfPresent(Bool.self, forKey: .tls) ?? false
        trustAnyCertificate = try c.decodeIfPresent(Bool.self, forKey: .trustAnyCertificate) ?? false
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        savePassword = try c.decodeIfPresent(Bool.self, forKey: .savePassword) ?? false
        autoSignOn = try c.decodeIfPresent(Bool.self, forKey: .autoSignOn) ?? false
        wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
        enhanced = try c.decodeIfPresent(Bool.self, forKey: .enhanced) ?? false
        codePage = try c.decodeIfPresent(Int.self, forKey: .codePage) ?? 37
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        style = try c.decodeIfPresent(StyleSettings.self, forKey: .style) ?? StyleSettings()
        lastUsed = try c.decodeIfPresent(Date.self, forKey: .lastUsed)
    }

    /// What the lists show: the name, or the host when no name was given.
    var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? host : n
    }

    var subtitle: String {
        var s = host
        if port != (tls ? 992 : 23) { s += ":\(port)" }
        if !user.isEmpty { s += "  ·  " + user }
        return s
    }
}

/// What a new connection starts from.
struct ProfileDefaults: Codable, Equatable {
    var style = StyleSettings()
    var wide = true
    var enhanced = false
    var codePage = 37

    init() {}

    enum CodingKeys: String, CodingKey { case style, wide, enhanced, codePage }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = try c.decodeIfPresent(StyleSettings.self, forKey: .style) ?? StyleSettings()
        wide = try c.decodeIfPresent(Bool.self, forKey: .wide) ?? false
        enhanced = try c.decodeIfPresent(Bool.self, forKey: .enhanced) ?? false
        codePage = try c.decodeIfPresent(Int.self, forKey: .codePage) ?? 37
    }

    /// Copies the defaults into a connection.
    func apply(to profile: inout ConnectionProfile) {
        profile.style = style
        profile.wide = wide
        profile.enhanced = enhanced
        profile.codePage = codePage
    }
}

/// The host code pages of the Go core, with the names a person looks for.
enum CodePages {
    /// The languages of a page, for whoever types "German" and not "Germany".
    private static let languages: [Int: String] = [
        37: "English American Dutch Portuguese Brazilian", 273: "German Deutsch", 277: "Danish Norwegian",
        278: "Finnish Swedish", 280: "Italian", 284: "Spanish", 285: "English British UK", 297: "French",
        500: "Multinational Belgian Swiss", 870: "Polish Czech Slovak Hungarian Croatian Slovenian Romanian Latin-2",
        871: "Icelandic", 875: "Greek", 1025: "Russian Bulgarian Serbian Macedonian", 1026: "Turkish",
        1140: "English American Dutch Portuguese", 1141: "German Deutsch", 1142: "Danish Norwegian",
        1143: "Finnish Swedish", 1144: "Italian", 1145: "Spanish", 1146: "English British UK", 1147: "French",
        1148: "Multinational Belgian Swiss", 1149: "Icelandic",
        1153: "Polish Czech Slovak Hungarian Croatian Slovenian Romanian Latin-2",
        290: "Japanese", 1027: "Japanese", 833: "Korean", 836: "Chinese", 28709: "Chinese Taiwanese",
        838: "Thai", 1160: "Thai", 1112: "Latvian Lithuanian", 1156: "Latvian Lithuanian",
        1122: "Estonian", 1157: "Estonian", 1123: "Ukrainian", 1158: "Ukrainian",
        1130: "Vietnamese", 1164: "Vietnamese", 1132: "Lao", 1154: "Russian Bulgarian Serbian", 1155: "Turkish",
    ]

    /// What the row of a form shows for a page: "37  USA, Canada, ...".
    static func label(_ page: Int) -> String {
        for item in all where item.0 == page { return "\(item.0)  \(item.1)" }
        return String(page)
    }

    /// The pages by number that fit what was typed: every typed word has to start a word of
    /// the number (37 or 037), the countries or the languages. Nothing typed: all of them.
    static func matching(_ query: String) -> [(Int, String)] {
        let sorted = all.sorted { $0.0 < $1.0 }
        let wanted = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if wanted.isEmpty { return sorted }
        return sorted.filter { item in
            let number = String(item.0)
            let text = item.1 + " " + (languages[item.0] ?? "")
            var words = text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            words.append(number)
            words.append(String(repeating: "0", count: max(0, 3 - number.count)) + number)
            words.append(String(repeating: "0", count: max(0, 5 - number.count)) + number)
            return wanted.allSatisfy { part in words.contains { $0.hasPrefix(part) } }
        }
    }

    static let all: [(Int, String)] = [
        (37, "USA, Canada, Netherlands, Portugal, Brazil"),
        (273, "Germany, Austria"),
        (277, "Denmark, Norway"),
        (278, "Finland, Sweden"),
        (280, "Italy"),
        (284, "Spain, Latin America"),
        (285, "United Kingdom"),
        (297, "France"),
        (500, "International (Belgium, Switzerland)"),
        (870, "Central Europe (Latin-2)"),
        (871, "Iceland"),
        (875, "Greece"),
        (1025, "Cyrillic"),
        (1026, "Turkey"),
        (1140, "USA, Canada (euro)"),
        (1141, "Germany, Austria (euro)"),
        (1142, "Denmark, Norway (euro)"),
        (1143, "Finland, Sweden (euro)"),
        (1144, "Italy (euro)"),
        (1145, "Spain (euro)"),
        (1146, "United Kingdom (euro)"),
        (1147, "France (euro)"),
        (1148, "International (euro)"),
        (1149, "Iceland (euro)"),
        (1153, "Central Europe (euro)"),
        (290, "Japan (Katakana, single-byte)"),
        (833, "Korea (single-byte)"),
        (836, "China, Simplified (single-byte)"),
        (838, "Thailand"),
        (1027, "Japan (Latin, single-byte)"),
        (1112, "Baltic (Latvia, Lithuania)"),
        (1122, "Estonia"),
        (1123, "Ukraine"),
        (1130, "Vietnam"),
        (1132, "Laos"),
        (1154, "Cyrillic (euro)"),
        (1155, "Turkey (euro)"),
        (1156, "Baltic (euro)"),
        (1157, "Estonia (euro)"),
        (1158, "Ukraine (euro)"),
        (1160, "Thailand (euro)"),
        (1164, "Vietnam (euro)"),
        (28709, "Taiwan, Traditional Chinese (single-byte)"),
    ]
}

// MARK: store

/// Everything the app remembers between starts, except passwords.
final class AppStore: ObservableObject {
    @Published var connections: [ConnectionProfile] = [] { didSet { save() } }
    @Published var defaults = ProfileDefaults() { didSet { save() } }
    @Published var onboarded = false { didSet { save() } }
    /// The introduction with the robot was seen or skipped; false shows it again.
    @Published var introSeen = false { didSet { save() } }
    /// The look around the demo system was finished: its card leaves the connections (the
    /// demo stays reachable from How it works).
    @Published var demoDone = false { didSet { save() } }
    /// Ask for Face ID, Touch ID or the device passcode before a saved password is used.
    @Published var confirmBeforePassword = true { didSet { save() } }
    /// The keyboard of iOS, or one of the app's own.
    @Published var keyboardLayout = KeyboardLayout.system { didSet { save() } }
    /// A session whose connection ended while the app was in the background is connected
    /// again when the app comes back.
    @Published var reconnectOnReturn = true { didSet { save() } }
    /// The device does not lock itself while a session is in front.
    @Published var keepAwake = false { didSet { save() } }
    /// With a keyboard attached: a small strip with F1 to F24 stands at the foot of a session.
    /// Off, the key bar stays as it is without a keyboard.
    @Published var hardwareStrip = true { didSet { save() } }
    /// A session as the old desk: the screen in a beige case, the keyboard of a display
    /// station below it (see DeskMode).
    @Published var retroDesk = DeskMode.halfOpen { didSet { save() } }
    /// Vibrations: keys, hotspots, scans, errors, the host's alarm, a new connection.
    @Published var haptics = true {
        didSet {
            Haptics.enabled = haptics
            save()
        }
    }

    private struct Saved: Codable {
        var connections: [ConnectionProfile]?
        var defaults: ProfileDefaults?
        var onboarded: Bool?
        var introSeen: Bool?
        var demoDone: Bool?
        var confirmBeforePassword: Bool?
        /// Builds before 0.16.0 knew one own keyboard, on or off; still written for them.
        var ownKeyboard: Bool?
        var keyboardLayout: KeyboardLayout?
        var haptics: Bool?
        var reconnectOnReturn: Bool?
        var keepAwake: Bool?
        var hardwareStrip: Bool?
        var retroDesk: DeskMode?
        /// The connections are stored in the order the home screen shows them (0.17.0).
        var ordered: Bool?
    }

    private static let key = "store.v1"
    /// A run with one of the TN5250_ test variables neither reads nor writes the real store.
    private let ephemeral: Bool
    private var loading = false

    init() {
        ephemeral = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("TN5250_") }
        if ephemeral {
            // Pictures of a test run start behind the introduction, unless they are of it.
            introSeen = ProcessInfo.processInfo.environment["TN5250_UITEST_INTRO"] == nil
        }
        guard !ephemeral, let data = UserDefaults.standard.data(forKey: AppStore.key),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        loading = true
        connections = saved.connections ?? []
        // Builds before 0.17.0 showed the last used first, then by name: that order is kept
        // once, from then on a connection stays where it is put.
        if !(saved.ordered ?? false) { connections = AppStore.formerOrder(connections) }
        defaults = saved.defaults ?? ProfileDefaults()
        onboarded = saved.onboarded ?? false
        // Whoever set the app up before the introduction existed is not held up by it.
        introSeen = saved.introSeen ?? (saved.onboarded ?? false)
        demoDone = saved.demoDone ?? false
        confirmBeforePassword = saved.confirmBeforePassword ?? true
        keyboardLayout = saved.keyboardLayout ?? ((saved.ownKeyboard ?? false) ? .classic : .system)
        haptics = saved.haptics ?? true
        reconnectOnReturn = saved.reconnectOnReturn ?? true
        keepAwake = saved.keepAwake ?? false
        hardwareStrip = saved.hardwareStrip ?? true
        retroDesk = saved.retroDesk ?? .halfOpen
        Haptics.enabled = haptics
        loading = false
    }

    private func save() {
        if ephemeral || loading { return }
        let saved = Saved(connections: connections, defaults: defaults, onboarded: onboarded,
                          introSeen: introSeen, demoDone: demoDone, confirmBeforePassword: confirmBeforePassword,
                          ownKeyboard: keyboardLayout != .system, keyboardLayout: keyboardLayout,
                          haptics: haptics, reconnectOnReturn: reconnectOnReturn, keepAwake: keepAwake,
                          hardwareStrip: hardwareStrip, retroDesk: retroDesk, ordered: true)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: AppStore.key)
        }
    }

    /// The order of the home screen before 0.17.0: last used first, then by name.
    private static func formerOrder(_ list: [ConnectionProfile]) -> [ConnectionProfile] {
        return list.sorted { a, b in
            switch (a.lastUsed, b.lastUsed) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
        }
    }

    /// Puts a connection where another one stands (a row of the home screen dragged over
    /// another). The order of the list is the order on the screen; a new connection is last.
    func move(_ id: UUID, onto target: UUID) {
        guard id != target, let from = connections.firstIndex(where: { $0.id == id }),
              let to = connections.firstIndex(where: { $0.id == target }) else { return }
        var list = connections
        let item = list.remove(at: from)
        list.insert(item, at: to)
        connections = list
    }

    func upsert(_ profile: ConnectionProfile) {
        if let i = connections.firstIndex(where: { $0.id == profile.id }) {
            connections[i] = profile
        } else {
            connections.append(profile)
        }
    }

    func remove(_ profile: ConnectionProfile) {
        Keychain.delete(for: profile.id)
        connections.removeAll { $0.id == profile.id }
    }

    func markUsed(_ id: UUID) {
        if let i = connections.firstIndex(where: { $0.id == id }) {
            connections[i].lastUsed = Date()
        }
    }

    /// A copy of a connection under a new identity; the saved password is not copied.
    func duplicate(_ profile: ConnectionProfile) {
        var copy = profile
        copy.id = UUID()
        copy.name = profile.title + " copy"
        copy.lastUsed = nil
        copy.savePassword = false
        copy.autoSignOn = false
        connections.append(copy)
    }

    /// A new connection as the editor first shows it.
    func blankProfile() -> ConnectionProfile {
        return ConnectionProfile()
    }
}

// MARK: keychain

/// Saved passwords: generic password items of this app, on this device only (not in iCloud,
/// not in a backup that is restored to another device).
enum Keychain {
    private static let service = "io.github.derkybertakt.tn5250-ios.password"

    private static func query(_ id: UUID) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
    }

    @discardableResult
    static func set(_ password: String, for id: UUID) -> Bool {
        SecItemDelete(query(id) as CFDictionary)
        var add = query(id)
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(for id: UUID) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func has(for id: UUID) -> Bool {
        var q = query(id)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(for id: UUID) {
        SecItemDelete(query(id) as CFDictionary)
    }
}

/// Face ID, Touch ID or the device passcode, asked before a saved password is used.
enum DeviceAuth {
    /// "Face ID", "Touch ID" or "your passcode", for the texts of the app.
    static var name: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "your passcode"
        }
    }

    /// Calls done(true) when the owner confirmed, or when the device has no passcode at all
    /// (then there is nothing to ask with).
    static func confirm(reason: String, done: @escaping (Bool) -> Void) {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            done(true)
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }
}
