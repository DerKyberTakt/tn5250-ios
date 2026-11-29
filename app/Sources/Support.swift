import AudioToolbox
import CoreHaptics
import UIKit

/// The vibrations of the app, in one place and behind one switch (Settings > Haptic
/// feedback). An iPad has no vibration motor: every call is a no-op there.
enum Haptics {
    /// Mirrors AppStore.haptics.
    static var enabled = true

    private static var engine: CHHapticEngine?

    /// A key of the app's own keyboard, a key of the key bar.
    static func key() {
        if !enabled { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    /// A hotspot was tapped, a selection started.
    static func tap() {
        if !enabled { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// A choice was made: one of several answers, a step of the walkthrough.
    static func tick() {
        if !enabled { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Something closed with a click: the padlock of an encrypted connection.
    static func snap() {
        if !enabled { return }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }

    /// Something heavy came down: the robot of the introduction lands.
    static func thud() {
        if !enabled { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    /// Something went through: a barcode was taken.
    static func success() {
        if !enabled { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// The keyboard locked with an error (the red X II of a 5250).
    static func error() {
        if !enabled { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    /// The host sounded the terminal alarm.
    static func alarm() {
        if !enabled { return }
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    /// A session connected: one longer buzz.
    static func connected() {
        buzz(seconds: 0.35)
    }

    private static func buzz(seconds: Double) {
        if !enabled { return }
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                engine = try CHHapticEngine()
            }
            try engine?.start()
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
                ],
                relativeTime: 0,
                duration: seconds)
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine?.makePlayer(with: pattern)
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            // No pattern player: the plain system vibration (iPhone only).
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }
}

/// Workstation ID templates, after the "Generate Workstation ID" of IBM i Access Client
/// Solutions and the same rules as the desktop terminal:
///   &USERN  the user of the connection      &COMPN  the kind of device (IPHONE, IPAD)
///   *       a letter A..Z that differs for each open session of the connection
///   =       a digit 0..9 that differs for each open session of the connection
/// The result is upper case, letters and digits only, at most 10 characters.
enum DeviceName {
    private static let maxLength = 10

    private static func clean(_ text: String) -> String {
        return String(text.uppercased().filter { ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") })
    }

    /// The name to ask the host for; empty when the template is empty (the host assigns one).
    /// ordinal counts the sessions that already use the template (0 for the first).
    static func expand(_ template: String, user: String, ordinal: Int) -> String {
        let trimmed = template.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "" }
        let hasLetter = trimmed.contains("*")
        let hasDigit = trimmed.contains("=")
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "IPAD" : "IPHONE"
        var base = trimmed.replacingOccurrences(of: "&COMPN", with: device, options: .caseInsensitive)
        base = base.replacingOccurrences(of: "&USERN", with: clean(user), options: .caseInsensitive)
        base = clean(base) // also drops * and =
        var suffix = ""
        if hasLetter, let scalar = Unicode.Scalar(65 + ((ordinal % 26) + 26) % 26) {
            suffix.append(Character(scalar))
        }
        if hasDigit {
            suffix += String(((ordinal % 10) + 10) % 10)
        }
        let room = max(1, maxLength - suffix.count)
        return String((String(base.prefix(room)) + suffix).prefix(maxLength))
    }

    /// A template asks for a different name per session.
    static func varies(_ template: String) -> Bool {
        return template.contains("*") || template.contains("=")
    }
}

/// "#RRGGBB" to and from a colour (the custom theme stores its colours as text).
enum HexColor {
    static func color(_ hex: String, fallback: UIColor) -> UIColor {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return fallback }
        return UIColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                       blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    static func text(_ color: UIColor) -> String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) { return "#000000" }
        let clamp: (CGFloat) -> Int = { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", clamp(r), clamp(g), clamp(b))
    }
}
