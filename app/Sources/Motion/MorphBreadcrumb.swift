import SwiftUI

/// A pill-shaped breadcrumb bar. When the trail changes the pill reshapes with a
/// spring instead of redrawing: a new crumb grows in out of blur and a removed one
/// retracts into blur. Trails longer than three levels fold the middle ones into a
/// "..." button that unfolds them when tapped.
struct MorphBreadcrumb: View {
    let trail: [String]
    let onSelect: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var unfolded = false

    init(trail: [String], onSelect: @escaping (Int) -> Void) {
        self.trail = trail
        self.onSelect = onSelect
    }

    /// One slot in the bar: a crumb (by index in the trail) or the fold button.
    private enum Entry: Hashable {
        case crumb(Int)
        case fold
    }

    private var entries: [Entry] {
        let count = trail.count
        if count > 3 && !unfolded {
            return [.crumb(0), .fold, .crumb(count - 1)]
        }
        var result: [Entry] = []
        for index in 0..<count {
            result.append(.crumb(index))
        }
        return result
    }

    private var spring: Animation? {
        if reduceMotion { return nil }
        return .spring(response: 0.45, dampingFraction: 0.78)
    }

    private var blurTransition: AnyTransition {
        if reduceMotion { return .identity }
        return .modifier(active: BreadcrumbBlur(radius: 6, opacity: 0),
                         identity: BreadcrumbBlur(radius: 0, opacity: 1))
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(entries, id: \.self) { entry in
                    entryView(entry)
                        .transition(blurTransition)
                }
            }
            .padding(.horizontal, 14)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
            .animation(spring, value: trail)
            .animation(spring, value: unfolded)
            .padding(.horizontal, 16)
        }
        .onChange(of: trail) { _ in
            unfolded = false
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func entryView(_ entry: Entry) -> some View {
        switch entry {
        case .crumb(let index):
            crumb(index)
        case .fold:
            HStack(spacing: 6) {
                caret
                Button {
                    Haptics.tap()
                    unfolded = true
                } label: {
                    Text(verbatim: "\u{2026}")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.6))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Show hidden levels"))
            }
        }
    }

    private func crumb(_ index: Int) -> some View {
        let title = index < trail.count ? trail[index] : ""
        let isLast = index == trail.count - 1
        return HStack(spacing: 6) {
            if index > 0 {
                caret
            }
            if isLast {
                Text(verbatim: title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text(verbatim: "Current page, \(title)"))
            } else {
                Button {
                    Haptics.tap()
                    onSelect(index)
                } label: {
                    Text(verbatim: title)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.6))
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Go to \(title)"))
            }
        }
    }

    private var caret: some View {
        return Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(Color.white.opacity(0.35))
            .accessibilityHidden(true)
    }
}

/// Blur plus fade, used as the in/out look of a crumb.
private struct BreadcrumbBlur: ViewModifier {
    let radius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        return content
            .blur(radius: radius)
            .opacity(opacity)
    }
}
