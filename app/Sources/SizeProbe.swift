import SwiftUI
import UIKit

/// Test runs in CI only (any TN5250_UITEST_ variable): writes the size of the window, the size
/// classes, the safe area and, where the system reports any, the reserved regions (the fold,
/// the cameras) to the log of the app, once for every change. The pictures of a run come
/// with these lines (shots/<device>-log.txt), so a device that is new to the project says
/// what sizes it has before a layout is built for it. Nothing is drawn, nothing is sent.
struct SizeProbeLayer: View {
    static let enabled = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("TN5250_UITEST_") }

    var body: some View {
        if SizeProbeLayer.enabled {
            SizeProbe().allowsHitTesting(false)
        } else {
            Color.clear.allowsHitTesting(false)
        }
    }
}

private struct SizeProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> SizeProbeView {
        return SizeProbeView(frame: .zero)
    }

    func updateUIView(_ view: SizeProbeView, context: Context) {}
}

private final class SizeProbeView: UIView {
    private var last = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        report()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        report()
    }

    private func number(_ value: CGFloat) -> String {
        return String(format: "%.1f", Double(value))
    }

    private func size(_ value: CGSize) -> String {
        return number(value.width) + "x" + number(value.height)
    }

    private func rect(_ value: CGRect) -> String {
        return "(" + number(value.origin.x) + "," + number(value.origin.y) + " " + size(value.size) + ")"
    }

    private func name(_ value: UIUserInterfaceSizeClass) -> String {
        switch value {
        case .compact: return "compact"
        case .regular: return "regular"
        default: return "unspecified"
        }
    }

    private func report() {
        guard let window = window else { return }
        TestPulse.hit("sizes")
        let insets = window.safeAreaInsets
        var line = "SIZES view=" + size(bounds.size)
        line += " window=" + size(window.bounds.size)
        line += " screen=" + size(window.screen.bounds.size)
        line += " scale=" + number(window.screen.scale)
        line += " horizontal=" + name(traitCollection.horizontalSizeClass)
        line += " vertical=" + name(traitCollection.verticalSizeClass)
        line += " idiom=\(traitCollection.userInterfaceIdiom.rawValue)"
        line += " safe=" + number(insets.top) + "/" + number(insets.left) + "/" + number(insets.bottom) + "/" + number(insets.right)
        if #available(iOS 27.1, *) {
            for region in reservedRegions(kind: .division, options: [.includeInactive]) {
                line += " division[frame=" + rect(region.frame) + " active=\(region.isActive)]"
            }
            for region in reservedRegions(kind: .occlusion, options: [.includeInactive]) {
                line += " occlusion[frame=" + rect(region.frame) + " active=\(region.isActive)]"
            }
        }
        if line == last { return }
        last = line
        TestLog.write(line)
    }
}

/// Test runs in CI only (TN5250_UITEST_HOOKS): counts how often the pieces of a session are
/// laid out and drawn, and writes the counts to the log every three seconds. An app that
/// keeps itself busy (a layout that never comes to rest) shows there as numbers that do not
/// stop; an app at rest writes nothing.
enum TestPulse {
    static let on = ProcessInfo.processInfo.environment["TN5250_UITEST_HOOKS"] != nil
    private static var counts: [String: Int] = [:]
    private static var timer: Timer?

    /// Called on the main thread only.
    static func hit(_ name: String) {
        if !on { return }
        counts[name, default: 0] += 1
        if timer != nil { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            if counts.isEmpty { return }
            let line = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            counts.removeAll()
            TestLog.write("PULSE " + line)
        }
    }
}

/// Test runs in CI only (any TN5250_UITEST_ variable): the lines the app writes about itself
/// also go to uitest-log.txt in its documents, where the build machine picks them up. The
/// log of a simulator comes back there without the text of its messages.
enum TestLog {
    static let on = ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("TN5250_UITEST_") }
    private static let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent("uitest-log.txt")
    private static let clock: DateFormatter = {
        let format = DateFormatter()
        format.dateFormat = "HH:mm:ss.SSS"
        return format
    }()

    static func write(_ line: String) {
        NSLog("%@", line)
        guard on, let file = file else { return }
        guard let data = (clock.string(from: Date()) + " " + line + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            try? data.write(to: file)
        }
    }
}
