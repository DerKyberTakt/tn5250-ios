import SwiftUI

/// A stack of thin glass plates seen in perspective, like an hourglass: plates
/// above the middle are seen from below, plates below it from above. Tapping a
/// plate opens it (it stands up to face the viewer, grows to 142 percent and
/// shows its content) while the others fold away. A vertical drag scrubs from
/// plate to plate. Closed plates show only the glass.
struct GlassStack<Item: Identifiable, Plate: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID?
    let plate: (Item) -> Plate

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragStartIndex: Int?

    init(items: [Item], selection: Binding<Item.ID?>, @ViewBuilder plate: @escaping (Item) -> Plate) {
        self.items = items
        _selection = selection
        self.plate = plate
    }

    /// Where one plate sits and how it is turned.
    private struct Pose {
        var offsetY: CGFloat
        var angle: Double
        var scale: CGFloat
        var opacity: Double
    }

    private var selectedIndex: Int? {
        guard let current = selection else { return nil }
        return items.firstIndex(where: { $0.id == current })
    }

    private var motion: Animation? {
        if reduceMotion { return nil }
        return .spring(response: 0.9, dampingFraction: 0.82)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if selection != nil {
                            Haptics.tap()
                            selection = nil
                        }
                    }
                ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                    plateView(item: pair.element, index: pair.offset, size: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .simultaneousGesture(scrub(size: geo.size))
            .animation(motion, value: selection)
        }
        .frame(minHeight: 320)
    }

    private func plateHeight(_ size: CGSize) -> CGFloat {
        let count = max(1, items.count)
        let wanted = size.height / CGFloat(count) * 1.25
        return max(44, min(72, wanted))
    }

    private func spacing(_ size: CGSize) -> CGFloat {
        guard items.count > 1 else { return 0 }
        let span = size.height - plateHeight(size)
        return span / CGFloat(items.count - 1) * 0.85
    }

    private func pose(index: Int, size: CGSize) -> Pose {
        let count = items.count
        let mid = Double(count - 1) / 2
        let norm: Double = mid > 0 ? (Double(index) - mid) / mid : 0
        let baseY = (CGFloat(index) - CGFloat(mid)) * spacing(size)
        if let open = selectedIndex {
            if open == index {
                return Pose(offsetY: 0, angle: 0, scale: 1.42, opacity: 1)
            }
            let direction: Double = index < open ? -1 : 1
            return Pose(offsetY: baseY + CGFloat(direction) * size.height * 0.18,
                        angle: direction * 62,
                        scale: 0.92,
                        opacity: 0.55)
        }
        return Pose(offsetY: baseY, angle: norm * 62, scale: 1, opacity: 1)
    }

    private func plateView(item: Item, index: Int, size: CGSize) -> some View {
        let pose = self.pose(index: index, size: size)
        let isOpen = selectedIndex == index
        let width = size.width * 0.68
        let height = plateHeight(size)
        return ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 1)
            plate(item)
                .padding(8)
                .opacity(isOpen ? 1 : 0)
        }
        .frame(width: width, height: height)
        .shadow(color: AppColors.accent.opacity(isOpen ? 0.35 : 0.12), radius: 10)
        .scaleEffect(pose.scale)
        .rotation3DEffect(.degrees(pose.angle), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .offset(y: pose.offsetY)
        .opacity(pose.opacity)
        .zIndex(isOpen ? 100 : Double(index))
        .onTapGesture {
            Haptics.tap()
            selection = isOpen ? nil : item.id
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Plate \(index + 1) of \(items.count)"))
        .accessibilityValue(Text(verbatim: isOpen ? "Open" : "Closed"))
        .accessibilityAddTraits(.isButton)
    }

    private func scrub(size: CGSize) -> some Gesture {
        return DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !items.isEmpty else { return }
                let start: Int
                if let existing = dragStartIndex {
                    start = existing
                } else {
                    start = selectedIndex ?? (items.count - 1) / 2
                    dragStartIndex = start
                }
                let step = max(28, spacing(size))
                let delta = Int((value.translation.height / step).rounded())
                let target = min(max(start + delta, 0), items.count - 1)
                if selectedIndex != target {
                    selection = items[target].id
                    Haptics.tap()
                }
            }
            .onEnded { _ in
                dragStartIndex = nil
            }
    }
}
