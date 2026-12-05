import XCTest

/// Drives a demo session through every keyboard, upright and on its side, and checks what a
/// picture alone does not prove: no key under the island or the notch, no key row under the
/// keyboard, no empty band between the screen, the key bar and the keyboard, and how many
/// rows of the 5250 screen stay in sight. One picture and one line of the report per state.
///
/// The folder for the pictures and the name of the device come from the environment
/// (TEST_RUNNER_SHOTS_DIR and TEST_RUNNER_SHOTS_DEVICE on the xcodebuild command).
final class LayoutTests: XCTestCase {
    private struct Box {
        var id: String
        var frame: CGRect
    }

    private var app = XCUIApplication()
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())
    private var device = "device"
    private var lines: [String] = []
    private var problems: [String] = []
    private var count = 0

    /// The space the status line and the padding of the key bar may take between the screen
    /// and the first row of keys, and between the last row of keys and the keyboard.
    private let allowedAbove: CGFloat = 36
    private let allowedBelow: CGFloat = 30

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        if let path = env["SHOTS_DIR"], !path.isEmpty { folder = URL(fileURLWithPath: path) }
        if let name = env["SHOTS_DEVICE"], !name.isEmpty { device = name }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testKeyboards() {
        for kind in ["system", "classic", "function"] {
            launch(keyboard: kind)
            check(kind + "-up")
            turn(.landscapeLeft)
            check(kind + "-side-up")
            if kind == "function" {
                tap("kb-Fn")
                check(kind + "-side-fnpage")
                tap("kb-ABC")
            }
            tap("bar-Hide kbd")
            check(kind + "-side-hidden", keyboard: false)
            tap("bar-Keyboard")
            check(kind + "-side-up-again")
            // Back upright with the keyboard still up.
            turn(.portrait)
            check(kind + "-back-up")
            if kind == "function" {
                tap("kb-Fn")
                check(kind + "-fnpage")
                tap("kb-ABC")
            }
            tap("bar-Hide kbd")
            check(kind + "-hidden", keyboard: false)
            app.terminate()
        }

        // Another keyboard chosen while a session is open.
        launch(keyboard: "system")
        turn(.landscapeLeft)
        tap("uitest-kbd-function")
        check("switch-side-system-to-function")
        tap("uitest-kbd-system")
        check("switch-side-function-to-system")
        turn(.portrait)
        tap("uitest-kbd-classic")
        check("switch-system-to-classic")
        tap("uitest-kbd-function")
        check("switch-classic-to-function")
        app.terminate()

        // The other side: the island or the notch at the other end.
        launch(keyboard: "classic")
        turn(.landscapeRight)
        check("classic-otherside-up")
        app.terminate()

        // The report also goes to the log of the run, in case the folder cannot be written.
        for line in lines {
            print("LAYOUT " + line)
        }
        let report = lines.joined(separator: "\n") + "\n"
        try? report.write(to: folder.appendingPathComponent("layout-" + device + ".txt"), atomically: true, encoding: .utf8)
        let found = problems.joined(separator: "\n") + (problems.isEmpty ? "" : "\n")
        try? found.write(to: folder.appendingPathComponent("problems-" + device + ".txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(problems.isEmpty, "\(problems.count) layout problems:\n" + problems.joined(separator: "\n"))
    }

    // MARK: steps

    private func launch(keyboard: String) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment = [
            "TN5250_UITEST_DEMO": "menu",
            "TN5250_UITEST_HOOKS": "1",
            "TN5250_UITEST_KEYBOARD": keyboard,
        ]
        app.launch()
        _ = app.descendants(matching: .any)["terminal"].waitForExistence(timeout: 20)
        Thread.sleep(forTimeInterval: 2.5)
    }

    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: 2.5)
    }

    private func tap(_ id: String) {
        let element = app.buttons[id].firstMatch
        if element.waitForExistence(timeout: 4) && element.isHittable {
            element.tap()
        } else {
            let line = String(format: "%@ after state %02d: %@ cannot be tapped (%@)", device, count, id,
                              element.exists ? "covered or out of sight" : "not there")
            problems.append(line)
            lines.append("    ! " + line)
        }
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func walk(_ node: XCUIElementSnapshot, _ visit: (XCUIElementSnapshot) -> Void) {
        visit(node)
        for child in node.children {
            walk(child, visit)
        }
    }

    private func facts(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in text.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { out[String(pair[0])] = String(pair[1]) }
        }
        return out
    }

    private func number(_ text: String?) -> CGFloat {
        return CGFloat(Double(text ?? "") ?? 0)
    }

    /// One state: the picture, the measurements, the problems.
    private func check(_ state: String, keyboard: Bool = true) {
        Thread.sleep(forTimeInterval: 0.8)
        count += 1
        let name = String(format: "%@-%02d-%@", device, count, state)
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        var found: [String] = []
        defer {
            for text in found {
                problems.append(name + ": " + text)
                lines.append("    ! " + text)
            }
        }
        guard let tree = try? app.snapshot() else {
            lines.append(name + " no snapshot")
            found.append("no snapshot of the app")
            return
        }
        var bar: [Box] = []
        var own: [Box] = []
        var system: [CGRect] = []
        var terminal: (frame: CGRect, value: String)?
        walk(tree) { node in
            let id = node.identifier
            if id.hasPrefix("bar-") {
                bar.append(Box(id: String(id.dropFirst(4)), frame: node.frame))
            } else if id.hasPrefix("kb-") {
                own.append(Box(id: String(id.dropFirst(3)), frame: node.frame))
            } else if id == "terminal" {
                terminal = (node.frame, (node.value as? String) ?? "")
            } else if node.elementType == .key {
                system.append(node.frame)
            }
        }
        let screen = tree.frame
        // The keyboard of iOS may stand outside the app's own tree.
        if keyboard && own.isEmpty && system.isEmpty {
            for letter in ["q", "p", "a", "l"] {
                let key = app.keys[letter].firstMatch
                if key.exists { system.append(key.frame) }
            }
        }
        guard let view = terminal else {
            lines.append(name + " no terminal")
            found.append("the 5250 screen is not there")
            return
        }
        let info = facts(view.value)
        let safe = (info["safe"] ?? "").split(separator: ",").map { CGFloat(Double($0) ?? 0) }
        let safeLeft = safe.count == 4 ? safe[0] : 0
        let safeRight = safe.count == 4 ? safe[2] : 0
        let visible = number(info["visible"])
        let screenBottom = view.frame.minY + (visible > 0 ? min(visible, view.frame.height) : view.frame.height)

        // Keys that are on the screen at all (a scrolling row has more to its right).
        let shownBar = bar.filter { $0.frame.maxX > 0 && $0.frame.minX < screen.width && $0.frame.height > 0 }
        let rowTops = Set(shownBar.map { ($0.frame.minY / 4).rounded() })
        let barTop = shownBar.map { $0.frame.minY }.min()
        let barBottom = shownBar.map { $0.frame.maxY }.max()
        let keyFrames = own.isEmpty ? system : own.map { $0.frame }
        let keyboardTop = keyFrames.map { $0.minY }.min()

        if shownBar.isEmpty {
            found.append("no key bar")
        }
        // 1. Nothing under the island or the notch.
        if rowTops.count > 1 {
            let hidden = shownBar.filter { $0.frame.minX < safeLeft - 1 || $0.frame.maxX > screen.width - safeRight + 1 }
            if !hidden.isEmpty {
                found.append("keys of the bar outside the safe area: " + hidden.map { $0.id }.joined(separator: " "))
            }
        } else if let first = shownBar.min(by: { $0.frame.minX < $1.frame.minX }), first.frame.minX < safeLeft - 1 {
            found.append(String(format: "the first key of the bar (%@) starts at %.0f, the safe area at %.0f", first.id, Double(first.frame.minX), Double(safeLeft)))
        }
        let outside = own.filter { $0.frame.minX < safeLeft - 1 || $0.frame.maxX > screen.width - safeRight + 1 }
        if !outside.isEmpty {
            found.append("keys of the keyboard outside the safe area: " + outside.map { $0.id }.joined(separator: " "))
        }
        // 2. No key of the bar under the keyboard.
        if keyboard {
            if let top = keyboardTop {
                let covered = shownBar.filter { $0.frame.maxY > top + 1 }
                if !covered.isEmpty {
                    found.append(String(format: "%d keys of the bar reach under the keyboard (its keys start at %.0f): ", covered.count, Double(top))
                        + covered.prefix(6).map { $0.id }.joined(separator: " "))
                }
            } else {
                found.append("no keyboard on the screen")
            }
        }
        // 3. No empty band, nothing on top of the screen.
        var above: CGFloat = 0
        var below: CGFloat = 0
        if let top = barTop {
            above = top - screenBottom
            if above < -1 {
                found.append(String(format: "the key bar covers %.0f pt of the 5250 screen", Double(-above)))
            } else if above > allowedAbove {
                found.append(String(format: "an empty band of %.0f pt between the 5250 screen and the key bar", Double(above)))
            }
        }
        if keyboard, let bottom = barBottom, let top = keyboardTop {
            below = top - bottom
            if below > allowedBelow {
                found.append(String(format: "an empty band of %.0f pt between the key bar and the keyboard", Double(below)))
            }
        }
        let keyboardHeight = keyboardTop.map { screen.height - $0 } ?? 0
        lines.append(String(format: "%@ %.0fx%.0f rows=%@/%@ cell=%@x%@ stretch=%@ screen=%.0f..%.0f bar=%.0f..%.0f (%d rows of keys) keyboard-from=%.0f (%.0f pt) gap-above=%.0f gap-below=%.0f safe=%@",
                            name, Double(screen.width), Double(screen.height), info["rows"] ?? "?", info["of"] ?? "?",
                            info["cellW"] ?? "?", info["cellH"] ?? "?", info["stretch"] ?? "?",
                            Double(view.frame.minY), Double(screenBottom), Double(barTop ?? 0), Double(barBottom ?? 0), rowTops.count,
                            Double(keyboardTop ?? 0), Double(keyboardHeight), Double(above), Double(below), info["safe"] ?? "?"))
    }
}
