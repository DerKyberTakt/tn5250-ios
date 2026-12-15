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
        NSLog("%@", line)
    }
}
