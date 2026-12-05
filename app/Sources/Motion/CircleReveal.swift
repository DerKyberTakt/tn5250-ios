import SwiftUI

extension View {
    /// Covers the view with `content` by growing a circle out of `origin` (a point
    /// in the view's own bounds, for example the menu button). Closing folds the
    /// circle back into that point. A tap that flips the state mid-way reverses
    /// from where the circle is. With Reduce Motion the content just cross-fades.
    func circleReveal<Content: View>(isPresented: Binding<Bool>,
                                     origin: UnitPoint,
                                     @ViewBuilder content: @escaping () -> Content) -> some View {
        return modifier(CircleRevealModifier(isPresented: isPresented,
                                             origin: origin,
                                             overlayContent: content))
    }
}

/// Keeps the progress state and mounts or removes the overlay.
private struct CircleRevealModifier<Overlay: View>: ViewModifier {
    @Binding var isPresented: Bool
    let origin: UnitPoint
    let overlayContent: () -> Overlay

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mounted: Bool
    @State private var progress: CGFloat
    @State private var generation = 0

    init(isPresented: Binding<Bool>, origin: UnitPoint, overlayContent: @escaping () -> Overlay) {
        _isPresented = isPresented
        self.origin = origin
        self.overlayContent = overlayContent
        _mounted = State(initialValue: isPresented.wrappedValue)
        _progress = State(initialValue: isPresented.wrappedValue ? 1 : 0)
    }

    func body(content: Content) -> some View {
        ZStack {
            content
            if mounted {
                GeometryReader { geo in
                    layer(size: geo.size)
                }
                .allowsHitTesting(isPresented)
            }
        }
        .onChange(of: isPresented) { open in
            setOpen(open)
        }
    }

    @ViewBuilder
    private func layer(size: CGSize) -> some View {
        if reduceMotion {
            overlayContent()
                .frame(width: size.width, height: size.height)
                .opacity(Double(progress))
        } else {
            ZStack {
                overlayContent()
                    .frame(width: size.width, height: size.height)
                    .mask(RevealCircleShape(progress: progress, origin: origin))
                    .contentShape(RevealCircleShape(progress: progress, origin: origin))
                RevealRing(progress: progress, origin: origin)
                    .allowsHitTesting(false)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func setOpen(_ open: Bool) {
        generation += 1
        let token = generation
        let opening: Double = reduceMotion ? 0.25 : 0.9
        let closing: Double = reduceMotion ? 0.25 : 0.6
        if open {
            mounted = true
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: opening)) {
                    progress = 1
                }
            }
        } else {
            withAnimation(.easeInOut(duration: closing)) {
                progress = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + closing + 0.05) {
                if token == generation && !isPresented {
                    mounted = false
                }
            }
        }
    }
}

/// Distance from `point` to the farthest corner of `rect`.
private func farthestCorner(of rect: CGRect, from point: CGPoint) -> CGFloat {
    let corners = [
        CGPoint(x: rect.minX, y: rect.minY),
        CGPoint(x: rect.maxX, y: rect.minY),
        CGPoint(x: rect.minX, y: rect.maxY),
        CGPoint(x: rect.maxX, y: rect.maxY)
    ]
    var best: CGFloat = 0
    for corner in corners {
        let dx = corner.x - point.x
        let dy = corner.y - point.y
        let distance = (dx * dx + dy * dy).squareRoot()
        if distance > best { best = distance }
    }
    // A little more than to the corner: the screen under the circle also fills the
    // edges of the display that lie outside the safe area.
    return best + 120
}

/// A circle around `origin` whose radius is `progress` of the way to the farthest corner.
private struct RevealCircleShape: Shape {
    var progress: CGFloat
    let origin: UnitPoint

    var animatableData: CGFloat {
        get { return progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.minX + origin.x * rect.width,
                             y: rect.minY + origin.y * rect.height)
        let radius = max(0, progress) * farthestCorner(of: rect, from: center)
        return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                      width: radius * 2, height: radius * 2))
    }
}

/// The thin accent ring at the circle's edge. It fades out as the circle finishes opening.
private struct RevealRing: View, Animatable {
    var progress: CGFloat
    let origin: UnitPoint

    var animatableData: CGFloat {
        get { return progress }
        set { progress = newValue }
    }

    var body: some View {
        let fadeStart: CGFloat = 0.8
        let fade = progress <= fadeStart ? 0 : min(1, (progress - fadeStart) / (1 - fadeStart))
        let opacity: Double = progress <= 0 ? 0 : Double(1 - fade)
        return RevealCircleShape(progress: progress, origin: origin)
            .stroke(AppColors.accent, lineWidth: 2)
            .shadow(color: AppColors.accent.opacity(0.6), radius: 6)
            .opacity(opacity)
    }
}
